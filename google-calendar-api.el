;;; google-calendar-api.el --- Calendar submodule of google-api  -*- lexical-binding: t; -*-

;; Copyright (C) 2021 Naoya Yamashita

;; Author: Naoya Yamashita <conao3@gmail.com>
;; Keywords: convenience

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

;; Calendar submodule of google-api.

;;; Code:

(require 'google-api)

(defclass google-api-calendar-token (google-api-token)
  ((api-url :initform "https://www.googleapis.com/calendar/v3")
   (auth-url :initform "https://accounts.google.com/o/oauth2/auth")
   (token-url :initform "https://www.googleapis.com/oauth2/v3/token")

   (client-id :initarg :client-id)
   (client-secret :initarg :client-secret)
   (scope :initarg :scope :initform "https://www.googleapis.com/auth/calendar"))
  "Store credentials for the Google Calendar API.")

(define-obsolete-function-alias 'google-calendar-api-token
  #'google-api-calendar-token "0.0.2")

(define-obsolete-function-alias 'google-calendar-api-token-p
  #'google-api-calendar-token-p "0.0.2")

(put 'google-calendar-api-token 'cl--class
     (cl-find-class 'google-api-calendar-token))
(put 'google-calendar-api-token 'cl-deftype-satisfies
     (get 'google-api-calendar-token 'cl-deftype-satisfies))

(provide 'google-calendar-api)

;;; google-calendar-api.el ends here
