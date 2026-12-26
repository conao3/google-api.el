;;; google-api.el --- Google API utilities  -*- lexical-binding: t; -*-

;; Copyright (C) 2020  Naoya Yamashita

;; Author: Naoya Yamashita <conao3@gmail.com>
;; Version: 0.0.1
;; Keywords: convenience
;; Package-Requires: ((emacs "27.1") (oauth2 "0.18.4") (oauth2-request "1.0.0") (request "0.3.3"))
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

;; Use `google-api-fetch-discovery' to read a REST Discovery document
;; and `google-api-generate-methods' to build its callable methods.
;; See README.org for an example.


;;; Code:

(require 'cl-lib)
(require 'eieio)
(require 'json)
(require 'oauth2)
(require 'oauth2-request)
(require 'request)
(require 'subr-x)
(require 'url-parse)
(require 'url-util)

(defgroup google-api nil
  "Google API utilities."
  :group 'convenience
  :link '(url-link :tag "GitHub" "https://github.com/conao3/google-api.el"))

(defclass google-api-token ()
  ((api-url :allocation :class)
   (auth-url :allocation :class)
   (token-url :allocation :class)
   (client-id :initarg :client-id)
   (client-secret :initarg :client-secret)
   (scope :initarg :scope)
   (token :initarg :token :initform nil))
  "Store credentials and endpoints for a Google API."
  :abstract t)

(define-error 'google-api-error "Google API error")
(define-error 'google-api-discovery-error "Invalid Discovery document"
  'google-api-error)
(define-error 'google-api-parameter-error "Invalid API parameter"
  'google-api-error)
(define-error 'google-api-http-error "Google API HTTP error" 'google-api-error)
(define-error 'google-api-transport-error "Google API transport error"
  'google-api-error)
(define-error 'google-api-json-error "Invalid Google API JSON"
  'google-api-error)

(defconst google-api--path-variable "{\\(\\+?\\)\\([[:alnum:]_.%-]+\\)}"
  "Match a simple or reserved Discovery URI template expression.")

(defun google-api--read-json (text)
  "Decode JSON TEXT with string keys and vector arrays."
  (with-temp-buffer
    (insert text)
    (goto-char (point-min))
    (let* ((json-object-type 'hash-table)
           (json-array-type 'vector)
           (json-key-type 'string)
           (json-false :json-false)
           (json-null nil)
           (data (json-read)))
      (skip-chars-forward " \t\r\n")
      (unless (eobp)
        (signal 'json-error '("Trailing content after JSON value")))
      data)))

(defun google-api--object (value field)
  "Return Discovery object VALUE for FIELD, treating omission as empty."
  (cond
   ((hash-table-p value) value)
   ((null value) (make-hash-table :test 'equal))
   (t (signal 'google-api-discovery-error
              (list (format "Expected an object for %s" field))))))

(defun google-api--validate-discovery (doc)
  "Validate and return the decoded Discovery document DOC."
  (unless (and (hash-table-p doc)
               (or (equal (gethash "kind" doc) "discovery#restDescription")
                   (and (null (gethash "kind" doc))
                        (or (gethash "rootUrl" doc) (gethash "baseUrl" doc)))))
    (signal 'google-api-discovery-error '("Expected a REST Discovery document")))
  (google-api--object (gethash "schemas" doc) "schemas")
  doc)

(defun google-api-parse-discovery (text)
  "Parse JSON TEXT as a REST Discovery document.
Return the document as a hash table with string keys.  The
\"schemas\" member retains the schema definitions and \"$ref\" values."
  (unless (stringp text)
    (signal 'google-api-discovery-error '("Expected JSON text")))
  (condition-case err
      (google-api--validate-discovery (google-api--read-json text))
    ((json-error end-of-file end-of-buffer)
     (signal 'google-api-discovery-error (cdr err)))))

(defun google-api-read-discovery-file (file)
  "Read and parse the local UTF-8 Discovery document at FILE.
File access errors retain their usual `file-error' condition."
  (when (or (not (stringp file))
            (file-remote-p file)
            (file-remote-p default-directory))
    (signal 'google-api-discovery-error '("Expected a local Discovery file")))
  (with-temp-buffer
    (let ((coding-system-for-read 'utf-8-auto))
      (insert-file-contents file))
    (google-api-parse-discovery (buffer-string))))

(defun google-api--http-url-p (url)
  "Return non-nil for an absolute HTTP or HTTPS URL without user info."
  (and (stringp url)
       (string-match-p "\\`https?://" url)
       (not (string-match-p "[[:space:][:cntrl:]\\\\]" url))
       (let ((parsed (url-generic-parse-url url)))
         (and (not (string-empty-p (or (url-host parsed) "")))
              (not (url-user parsed))
              (not (url-password parsed))
              (not (url-target parsed))))))

(defun google-api--join-path (base path)
  "Append PATH to BASE with exactly one slash."
  (concat (string-trim-right base "/+") "/" (string-trim-left path "/+")))

(defun google-api--base-url (doc endpoint)
  "Return the base URL from DOC, or use the explicit API ENDPOINT."
  (let* ((root (gethash "rootUrl" doc))
         (service (gethash "servicePath" doc ""))
         (base (or endpoint
                   (if root
                       (when (and (google-api--http-url-p root)
                                  (not (string-match-p "[?#]" root))
                                  (stringp service)
                                  (not (string-match-p "[?#{}]" service)))
                         (google-api--join-path root service))
                     (gethash "baseUrl" doc)))))
    (unless (and (google-api--http-url-p base)
                 (not (string-match-p "[?#{}]" base)))
      (signal 'google-api-discovery-error '("Invalid API base URL")))
    base))

(defun google-api--query-value (value)
  "Convert parameter VALUE to its wire representation."
  (cond
   ((or (stringp value) (numberp value)) (format "%s" value))
   ((eq value t) "true")
   ((eq value :json-false) "false")
   (t (signal 'google-api-parameter-error '("Expected a scalar value")))))

(defun google-api--validate-parameters (params)
  "Require PARAMS to be an alist with nonempty string keys."
  (unless (and (proper-list-p params)
               (cl-every (lambda (pair)
                           (and (consp pair)
                                (stringp (car pair))
                                (not (string-empty-p (car pair)))))
                         params))
    (signal 'google-api-parameter-error
            '("Expected a parameter alist with string keys"))))

(defun google-api--query-parameters (definitions params)
  "Build query arguments from Discovery DEFINITIONS and caller PARAMS."
  (let (query)
    (maphash
     (lambda (name definition)
       (when (and (eq t (gethash "required" definition))
                  (null (assoc name params)))
         (signal 'google-api-parameter-error
                 (list (format "Missing required parameter %s" name)))))
     definitions)
    (dolist (pair params)
      (let* ((name (car pair))
             (value (cdr pair))
             (definition (gethash name definitions))
             (location (and definition (gethash "location" definition))))
        (cond
         ((equal location "query")
          (if (and (eq t (gethash "repeated" definition))
                   (or (vectorp value) (listp value)))
              (progn
                (when (and (listp value) (not (proper-list-p value)))
                  (signal 'google-api-parameter-error
                          (list (format "Expected a proper list for %s" name))))
                (when (and (zerop (length value))
                           (eq t (gethash "required" definition)))
                  (signal 'google-api-parameter-error
                          (list (format "Missing required parameter %s" name))))
                (mapc (lambda (item)
                        (push (cons name (google-api--query-value item)) query))
                      value))
            (push (cons name (google-api--query-value value)) query)))
         ((not (equal location "path"))
          (signal 'google-api-parameter-error
                  (list (format "Unknown parameter %s" name)))))))
    (nreverse query)))

(defun google-api--expand-path (path params)
  "Expand simple and reserved variables in PATH using PARAMS."
  (replace-regexp-in-string
   google-api--path-variable
   (lambda (expression)
     (let* ((reserved (eq (aref expression 1) ?+))
            (name (substring expression (if reserved 2 1) -1))
            (pair (assoc name params)))
       (unless pair
         (signal 'google-api-parameter-error
                 (list (format "Missing path parameter %s" name))))
       (save-match-data
         (let ((value (google-api--query-value (cdr pair))))
           (if reserved
               (mapconcat #'url-hexify-string (split-string value "/" nil) "/")
             (url-hexify-string value))))))
   path t t))

(defun google-api--decode-response (response)
  "Decode RESPONSE or signal an API condition with its status and details."
  (let ((status (request-response-status-code response))
        (raw (request-response-data response))
        (state (request-response-symbol-status response))
        (cause (request-response-error-thrown response)))
    (cond
     ((and status (not (<= 200 status 299)))
      (let* ((data (and raw (ignore-errors (google-api--read-json raw))))
             (details (and (hash-table-p data) (gethash "error" data)))
             (message (and (hash-table-p details) (gethash "message" details))))
        (signal 'google-api-http-error
                (list (format "HTTP %d%s" status
                              (if (stringp message) (concat ": " message) ""))
                      status data))))
     ((or cause (null status) (eq state 'abort))
      (signal 'google-api-transport-error
              (list state cause)))
     ((and raw (not (string-blank-p raw)))
      (condition-case err
          (google-api--read-json raw)
        ((json-error end-of-file end-of-buffer)
         (signal 'google-api-json-error (list status err))))))))

(cl-defun google-api--request
    (url &key (method "GET") query body token callback (timeout 30))
  "Send METHOD to URL with QUERY, JSON BODY and optional OAuth2 TOKEN.
Use CALLBACK for asynchronous completion and TIMEOUT to bound the request."
  (let* ((headers (if body '(("Accept" . "application/json")
                             ("Content-Type" . "application/json"))
                   '(("Accept" . "application/json"))))
         (args (list :type method :params query :data body
                     :headers headers :encoding 'binary :timeout timeout
                     :parser (lambda ()
                               (decode-coding-string
                                (encode-coding-string (buffer-string) 'binary)
                                'utf-8))
                     :sync (null callback)))
         (credential (if (and (eieio-object-p token)
                              (object-of-class-p token 'google-api-token))
                         (oref token token)
                       token)))
    (when (and token (not (oauth2-token-p credential)))
      (signal 'google-api-parameter-error '("Expected an OAuth2 token")))
    (when callback
      (setq args
            (plist-put args :complete
                       (cl-function
                        (lambda (&key response &allow-other-keys)
                          (let (data failure)
                            (condition-case err
                                (setq data (google-api--decode-response response))
                              (google-api-error (setq failure err)))
                            (funcall callback data failure)))))))
    (let ((response (if credential
                        (apply #'oauth2-request credential url args)
                      (apply #'request url args))))
      (if callback response (google-api--decode-response response)))))

(cl-defun google-api-fetch-discovery (url &key (timeout 30))
  "Fetch and parse a REST Discovery document at URL.
TIMEOUT is in seconds.  To parse a local file, use
`google-api-read-discovery-file'."
  (unless (google-api--http-url-p url)
    (signal 'google-api-discovery-error '("Invalid Discovery URL")))
  (google-api--validate-discovery (google-api--request url :timeout timeout)))

(defun google-api--make-method (base shared method)
  "Build a callable method from BASE, SHARED parameters and METHOD."
  (let* ((verb (gethash "httpMethod" method))
         (path (gethash "path" method))
         (definitions (copy-hash-table shared))
         (case-fold-search nil)
         path-names
         (strip-variable (lambda (expression)
                           (push (match-string 2 expression) path-names)
                           "")))
    (unless (and (stringp verb) (string-match-p "\\`[A-Z]+\\'" verb)
                 (stringp path)
                 (not (string-match-p "[?#[:space:][:cntrl:]\\\\]" path))
                 (not (string-match-p "[{}]"
                                      (replace-regexp-in-string
                                       google-api--path-variable strip-variable path))))
      (signal 'google-api-discovery-error '("Invalid HTTP method or path template")))
    (maphash (lambda (name value)
               (puthash name (google-api--object value name) definitions))
             (google-api--object (gethash "parameters" method) "parameters"))
    (maphash
     (lambda (name definition)
       (when (and (eq t (gethash "required" definition))
                  (equal "path" (gethash "location" definition))
                  (not (member name path-names)))
         (signal 'google-api-discovery-error
                 (list (format "Required parameter %s missing from path %s" name path)))))
     definitions)
    (cl-function
     (lambda (&optional params &key (body nil body-p) token callback (timeout 30))
       (google-api--validate-parameters params)
       (let ((expanded (google-api--expand-path path params)))
         ;; HTTP clients can normalize literal dot segments to a different path.
         (when (string-match-p "\\(?:\\`\\|/\\)\\.\\.?\\(?:/\\|\\'\\)" expanded)
           (signal 'google-api-parameter-error
                   '("Dot segments are not allowed in API paths")))
         (google-api--request
          (google-api--join-path base expanded)
          :method verb :query (google-api--query-parameters definitions params)
          :body (when body-p (encode-coding-string (json-encode body) 'utf-8))
          :token token :callback callback :timeout timeout))))))

(cl-defun google-api-generate-methods (document &key endpoint method-ids)
  "Build an alist of (METHOD-ID . FUNCTION) from Discovery DOCUMENT.
Use ENDPOINT as the full API base URL when supplied.  Send credentials
only to endpoints and documents you trust.  If METHOD-IDS is a nonempty
list of method ID strings, generate only those methods and signal
`google-api-discovery-error' if any ID is absent.  The alist is sorted by
method ID, regardless of the order of METHOD-IDS.

Each function accepts a string-keyed parameter alist and keyword
arguments :body (a Lisp value accepted by `json-encode'), :token (an
`oauth2-token' or a populated `google-api-token'), and :timeout in
seconds.  Use vectors or lists for repeated query values, t and
:json-false for booleans.  For a method without parameters, pass nil.

Return decoded JSON in synchronous calls.  With :callback, return a
`request' response and call the callback with (DATA CONDITION) upon
completion.  Argument errors can signal before the request starts."
  (google-api--validate-discovery document)
  (unless (and (proper-list-p method-ids)
               (cl-every (lambda (id)
                           (and (stringp id) (not (string-empty-p id))))
                         method-ids))
    (signal 'google-api-parameter-error '("Expected a list of method ID strings")))
  (let ((base (google-api--base-url document endpoint))
        (shared (make-hash-table :test 'equal))
        (seen (make-hash-table :test 'equal))
        result)
    (maphash (lambda (name value)
               (puthash name (google-api--object value name) shared))
             (google-api--object (gethash "parameters" document) "parameters"))
    (cl-labels
        ((visit (resource)
           (maphash
            (lambda (name value)
              (let* ((method (google-api--object value name))
                     (id (gethash "id" method)))
                (unless (and (stringp id) (not (string-empty-p id))
                             (not (gethash id seen)))
                  (signal 'google-api-discovery-error
                          (list (format "Missing or duplicate method ID for %s" name))))
                (puthash id t seen)
                (when (or (null method-ids) (member id method-ids))
                  (push (cons id (google-api--make-method base shared method)) result))))
            (google-api--object (gethash "methods" resource) "methods"))
           (maphash (lambda (name value) (visit (google-api--object value name)))
                    (google-api--object (gethash "resources" resource) "resources"))))
      (visit document))
    (let ((missing (cl-remove-if (lambda (id) (gethash id seen)) method-ids)))
      (when missing
        (signal 'google-api-discovery-error
                (list (format "Unknown method IDs: %s" (string-join missing ", "))))))
    (sort result (lambda (a b) (string< (car a) (car b))))))

(provide 'google-api)

;;; google-api.el ends here
