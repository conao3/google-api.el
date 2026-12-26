;;; google-api-tests.el --- Test definitions for google-api  -*- lexical-binding: t; -*-

;; Copyright (C) 2019  Naoya Yamashita

;; Author: Naoya Yamashita <conao3@gmail.com>
;; URL: https://github.com/conao3/google-api.el

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <http://www.gnu.org/licenses/>.

;;; Commentary:

;; Test definitions for `google-api'.


;;; Code:

(require 'cort)
(require 'google-api)
(require 'google-calendar-api)

(defconst google-api-test--mock-file
  (expand-file-name "mock_server.py" (file-name-directory load-file-name)))

(defun google-api-test--with-server (function)
  (let* ((user-emacs-directory (make-temp-file "google-api-test-" t))
         (oauth2-token-file (expand-file-name "mock.plstore" user-emacs-directory))
         (request-storage-directory (expand-file-name "request" user-emacs-directory))
         (output (generate-new-buffer " *google-api mock output*"))
         (log (generate-new-buffer " *google-api mock log*"))
         server)
    (unwind-protect
        (progn
          (setq server (make-process :name "google-api-loopback" :buffer output
                                     :command (list "python3" "-u" google-api-test--mock-file)
                                     :stderr log :noquery t))
          (let ((deadline (+ (float-time) 5)))
            (while (and (process-live-p server)
                        (< (float-time) deadline)
                        (with-current-buffer output
                          (save-excursion
                            (goto-char (point-min))
                            (not (search-forward "\n" nil t)))))
              (accept-process-output server 0.05)))
          (let ((port (with-current-buffer output
                        (string-to-number (buffer-string)))))
            (unless (> port 0)
              (error "Mock server did not start: %s" (with-current-buffer log (buffer-string))))
            (cl-letf (((symbol-function 'plstore-save) #'ignore))
              (funcall function (format "http://127.0.0.1:%d" port)))))
      (when (process-live-p server)
        (delete-process server))
      (kill-buffer output)
      (kill-buffer log)
      (delete-directory user-emacs-directory t))))

(defun google-api-test--condition (function)
  (condition-case err
      (funcall function)
    (google-api-error err)))

(defun google-api-test--async (method params)
  (let* ((results nil)
         (deadline (+ (float-time) 5))
         (response (funcall method params :timeout 4
                            :callback (lambda (data failure)
                                        (push (list data failure) results)))))
    (while (and (not results) (< (float-time) deadline))
      (accept-process-output nil 0.05))
    (unless (and (request-response-done-p response) (= (length results) 1))
      (error "Expected a completed request with exactly one callback"))
    (car results)))

(defun google-api-test--exercise-server (backend)
  (let ((request-backend backend))
    (google-api-test--with-server
     (lambda (base)
       (let* ((document (google-api-fetch-discovery (concat base "/discovery")))
              (methods (google-api-generate-methods document))
              (get (cdr (assoc "mock.catalog.items.get" methods)))
              (create (cdr (assoc "mock.catalog.items.create" methods)))
              (status (cdr (assoc "mock.status" methods)))
              (schema (gethash "Item" (gethash "schemas" document)))
              (params '(("name" . "青/42") ("tag" . ["one two" "three"])))
              (result (funcall get params))
              (async (google-api-test--async get params))
              (missing (google-api-test--async get '(("name" . "missing"))))
              (bad-json (google-api-test--condition
                         (lambda () (funcall get '(("name" . "bad-response"))))))
              (unavailable (google-api-test--condition
                            (lambda () (funcall get '(("name" . "unavailable"))))))
              (credential (make-oauth2-token :client-id "mock-client"
                                             :client-secret "mock-secret"
                                             :refresh-token "mock-refresh"
                                             :token-url (concat base "/token")))
              (token (google-api-calendar-token :token credential))
              (denied (google-api-test--condition
                       (lambda () (funcall get '(("name" . "private")) :token token))))
              (created (funcall create '(("parent" . "catalog/demo"))
                                :token token :body '(("name" . "青")))))
         (list (mapcar #'car methods)
               (gethash "type" schema)
               (gethash "name" result)
               (gethash "tags" result)
               (gethash "name" (car async))
               (cadr async)
               (car missing)
               (cl-subseq (cadr missing) 0 3)
               (gethash "message" (gethash "error" (nth 3 (cadr missing))))
               (cl-subseq bad-json 0 2)
               unavailable
               (funcall status)
               (cl-subseq denied 0 3)
               (gethash "name" created)
               (gethash "authorized" created)
               (oauth2-token-access-token credential)))))))

(defconst google-api-test--server-result
  '(("mock.catalog.items.create" "mock.catalog.items.get" "mock.status")
    "object" "青/42" ["one two" "three"] "青/42" nil nil
    (google-api-http-error "HTTP 404: Item not found" 404)
    "Item not found" (google-api-json-error 200)
    (google-api-http-error "HTTP 503" 503 nil) nil
    (google-api-http-error "HTTP 403: Insufficient scope" 403) "青" t "mock-access"))

(cort-deftest google-api-loopback
  '((:equal (google-api-test--exercise-server 'curl) google-api-test--server-result)
    (:equal (google-api-test--exercise-server 'url-retrieve) google-api-test--server-result)))

(defun google-api-test--aborted-request ()
  (with-temp-buffer
    (let ((response (make-request-response :-buffer (current-buffer)
                                           :status-code 200 :data "[42]"))
          results)
      (cl-letf (((symbol-function 'request)
                 (lambda (_url &rest args)
                   (request-abort response)
                   (funcall (plist-get args :complete) :response response)
                   response)))
        (google-api--request "https://example.invalid/items"
                             :callback (lambda (data failure)
                                         (push (list data failure) results))))
      results)))

(cort-deftest google-api-abort
  '((:equal (google-api-test--aborted-request)
            '((nil (google-api-transport-error abort nil))))))

(cort-deftest google-api-discovery
  '((:cort-error google-api-discovery-error (google-api-parse-discovery "[]"))
    (:cort-error google-api-discovery-error (google-api-parse-discovery "{"))
    (:cort-error google-api-discovery-error
     (google-api-parse-discovery "{\"kind\":\"discovery#restDescription\"} x"))
    (:cort-error google-api-discovery-error
     (google-api-parse-discovery "{\"rootUrl\":\"http://localhost\",\"schemas\":[]}"))
    (:cort-error google-api-discovery-error
     (google-api-generate-methods (google-api-parse-discovery "{\"baseUrl\":\"file:///tmp/\"}")))
    (:equal (google-api-test--generate-request) google-api-test--generated-request)
    (:cort-error google-api-parameter-error (google-api-test--call-method nil))
    (:cort-error google-api-parameter-error
     (google-api-test--call-method '(("id" . "x") ("unknown" . "y"))))))

(defconst google-api-test--path-discovery
  "{\"baseUrl\":\"https://example.org\",
    \"parameters\":{\"id\":{\"location\":\"path\",\"required\":true}},
    \"methods\":{
      \"bad\":{\"id\":\"bad\",\"httpMethod\":\"GET\",\"path\":\"items/{Id}\"},
      \"query\":{\"id\":\"query\",\"httpMethod\":\"GET\",\"path\":\"items\",
        \"parameters\":{\"id\":{\"location\":\"query\",\"required\":true}}},
      \"simple\":{\"id\":\"simple\",\"httpMethod\":\"GET\",\"path\":\"items/{id}\"},
      \"reserved\":{\"id\":\"reserved\",\"httpMethod\":\"GET\",\"path\":\"items/{+id}\"}}}")

(cort-deftest google-api-required-path
              '((:cort-error google-api-discovery-error
                             (google-api-generate-methods
                              (google-api-parse-discovery google-api-test--path-discovery)))
                (:equal (mapcar #'car (google-api-generate-methods
                                       (google-api-parse-discovery google-api-test--path-discovery)
                                       :method-ids '("simple" "reserved" "query")))
                        '("query" "reserved" "simple"))))

(defun google-api-test--call-method (parameters)
  (let* ((doc (google-api-parse-discovery
               "{\"baseUrl\":\"http://127.0.0.1/old\",
                 \"parameters\":{\"id\":{\"location\":\"query\"},\"flag\":{\"location\":\"query\"}},
                 \"methods\":{\"get\":{\"id\":\"test.get\",\"httpMethod\":\"GET\",
                   \"path\":\"{+id}:suffix\",\"parameters\":{\"id\":{\"location\":\"path\"}}}}}"))
         (method (cdar (google-api-generate-methods doc :endpoint "http://127.0.0.1/api/"))))
    (cl-letf (((symbol-function 'google-api--request) #'list))
      (funcall method parameters))))

(defun google-api-test--generate-request ()
  (google-api-test--call-method '(("id" . "a/b?c") ("flag" . :json-false))))

(defconst google-api-test--generated-request
  '("http://127.0.0.1/api/a/b%3Fc:suffix" :method "GET" :query (("flag" . "false"))
    :body nil :token nil :callback nil :timeout 30))

(defconst google-api-test--local-discovery
  "{\"baseUrl\":\"http://127.0.0.1/mock\",
    \"schemas\":{\"Item\":{\"description\":\"青\"}},
    \"methods\":{\"status\":{\"id\":\"sample.status\",\"httpMethod\":\"GET\",\"path\":\"status\"}},
    \"resources\":{\"items\":{\"methods\":{
      \"get\":{\"id\":\"sample.items.get\",\"httpMethod\":\"GET\",\"path\":\"items/{+name}\",
        \"parameters\":{\"tag\":{\"location\":\"query\",\"repeated\":true},
                        \"name\":{\"location\":\"path\"}}},
      \"unsupported\":{\"id\":\"sample.items.unsupported\",\"httpMethod\":\"GET\",
        \"path\":\"items/{name=*}\"}}}}}")

(defun google-api-test--with-discovery-file (text function &optional coding)
  "Write TEXT using CODING to a temporary file and call FUNCTION on it."
  (let ((file (make-temp-file "google-api-discovery-" nil ".json")))
    (unwind-protect
        (progn
          (let ((coding-system-for-write (or coding 'utf-8)))
            (write-region text nil file nil 'silent))
          (funcall function (google-api-read-discovery-file file)))
      (delete-file file))))

(defun google-api-test--local-call (doc)
  "Generate methods from DOC and return the mock request for one of them."
  (let* ((methods (google-api-generate-methods
                   doc :method-ids '("sample.status" "sample.items.get" "sample.status")))
         (get (cdr (assoc "sample.items.get" methods))))
    (list (mapcar #'car methods)
          (gethash "description" (gethash "Item" (gethash "schemas" doc)))
          (cl-letf (((symbol-function 'google-api--request) #'list))
            (funcall get '(("name" . "group/v1.2") ("tag" . ("a" "b"))))))))

(cort-deftest google-api-local-discovery
  '((:equal
     (google-api-test--with-discovery-file google-api-test--local-discovery
                                          #'google-api-test--local-call
                                          'utf-8-with-signature)
     '(("sample.items.get" "sample.status") "青"
      ("http://127.0.0.1/mock/items/group/v1.2" :method "GET"
       :query (("tag" . "a") ("tag" . "b")) :body nil :token nil :callback nil :timeout 30)))
    (:equal
     (google-api-test--with-discovery-file "{\"baseUrl\":\"http://localhost\"}"
                                          (lambda (document) (gethash "baseUrl" document)))
     "http://localhost")
    (:cort-error google-api-discovery-error
     (google-api-test--with-discovery-file "[]" #'identity))
    (:cort-error google-api-discovery-error
     (google-api-read-discovery-file "/ssh:example.invalid:/discovery.json"))
    (:cort-error google-api-discovery-error
     (google-api-generate-methods
      (google-api-parse-discovery google-api-test--local-discovery)))
    (:equal
     (google-api-test--condition
      (lambda ()
        (google-api-generate-methods
         (google-api-parse-discovery google-api-test--local-discovery)
         :method-ids '("sample.status" "sample.unknown"))))
     '(google-api-discovery-error "Unknown method IDs: sample.unknown"))
    (:cort-error google-api-parameter-error
     (google-api-generate-methods
      (google-api-parse-discovery google-api-test--local-discovery)
      :method-ids '("sample.status" . "sample.items.get")))))

(defun google-api-test--local-get (params)
  "Invoke a generated method with PARAMS without sending requests."
  (let ((get (cdar (google-api-generate-methods
                    (google-api-parse-discovery google-api-test--local-discovery)
                    :method-ids '("sample.items.get")))))
    (cl-letf (((symbol-function 'google-api--request) #'list))
      (funcall get params))))

(defun google-api-test--invalid-path (method path)
  "Generate a mock client using HTTP METHOD and PATH."
  (let* ((doc (google-api-parse-discovery google-api-test--local-discovery))
         (status (gethash "status" (gethash "methods" doc))))
    (puthash "httpMethod" method status)
    (puthash "path" path status)
    (google-api-generate-methods doc :method-ids '("sample.status"))))

(cort-deftest google-api-validation
  '((:cort-error google-api-discovery-error (google-api-parse-discovery 42))
    (:cort-error google-api-discovery-error (google-api-test--invalid-path "get" "items"))
    (:cort-error google-api-discovery-error (google-api-test--invalid-path "GET" "items\\old"))
    (:cort-error google-api-discovery-error (google-api-test--invalid-path "GET" "items\u0001"))
    (:cort-error google-api-parameter-error (google-api-test--local-get ["name" "x"]))
    (:cort-error google-api-parameter-error (google-api-test--local-get '(name . "x")))
    (:cort-error google-api-parameter-error (google-api-test--local-get '((name . "x"))))
    (:cort-error google-api-parameter-error
     (google-api-test--local-get '(("name" . "x") ("tag" "a" . "b"))))
    (:cort-error google-api-parameter-error
     (let ((tag (list "first")))
       (setcdr tag tag)
       (google-api-test--local-get (list '("name" . "x") (cons "tag" tag)))))
    (:cort-error google-api-parameter-error
     (google-api-test--local-get '(("name" . "."))))
    (:cort-error google-api-parameter-error
     (google-api-test--local-get '(("name" . "group/../item"))))))

(cort-deftest google-api-calendar
  '((:equal (oref (google-api-calendar-token) scope) "https://www.googleapis.com/auth/calendar")
    (:eq (oref (google-calendar-api-token :token 'example) token) 'example)
    (:eq (google-calendar-api-token-p (google-calendar-api-token)) t)
    (:eq (cl-typep (google-calendar-api-token) 'google-calendar-api-token) t)
    (:eq (cl-find-class 'google-calendar-api-token) (cl-find-class 'google-api-calendar-token))))

;;; google-api-tests.el ends here
