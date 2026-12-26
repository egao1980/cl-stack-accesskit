(in-package #:cl-stack-accesskit/tests)

;;; The native library: found in the overlay and loaded at ASDF load, its
;;; version, the errors with their restarts, and the float traps.

(deftest library-is-loaded-from-the-overlay-at-asdf-load
  ;; First on purpose: nothing in this suite has asked for the library yet.
  (let ((path (ak:accesskit-library-path)))
    (ok (and path (uiop:file-exists-p path)) "loading the system loaded a file")
    (ok (find-if (lambda (directory) (uiop:subpathp (truename path) directory)) (overlay-directories))
        "it comes from the overlay or from lib/ of the checkout, not from the system")
    (ok (cffi:foreign-symbol-pointer "accesskit_node_new") "and its functions are there")
    (ok (equal path (ak:load-accesskit-library)) "asking again answers the same path")))

(deftest platform-is-an-overlay-pair
  (let ((platform (ak:accesskit-platform)))
    (ok (stringp platform))
    (ok (= 1 (count #\- platform)) "<os>-<arch>, as in lib/")
    #+(and windows x86-64) (ok (string= "windows-amd64" platform))))

(deftest version-matches-the-header
  (ok (equal "0.24.0" (ffi:accesskit-header-version)) "the bindings know the release they were made from")
  (ok (equal "0.24.0" (ak:check-accesskit-version)) "the library says the same")
  (ok (uiop:string-prefix-p "0.24.0." (asdf:component-version (asdf:find-system "cl-stack-accesskit")))
      "and the system's version starts with it"))

(deftest version-mismatch-is-an-error-with-continue
  (let ((condition (condition-from (ak:check-accesskit-version "9.9.9"))))
    (ok (typep condition 'ak:accesskit-version-mismatch))
    (ok (typep condition 'ak:accesskit-error))
    (ok (equal "9.9.9" (ak:accesskit-version-mismatch-expected condition)))
    (ok (equal "0.24.0" (ak:accesskit-version-mismatch-actual condition)))
    (let ((text (princ-to-string condition)))
      (ok (and (search "9.9.9" text) (search "0.24.0" text)) "the report names both")))
  (ok (equal "0.24.0" (handler-bind ((ak:accesskit-version-mismatch #'continue))
                        (ak:check-accesskit-version "9.9.9")))
      "CONTINUE uses the library as it is"))

(deftest missing-library-is-an-error-naming-platform-and-overlay
  (call-with-empty-directory
   (lambda (directory)
     (let ((condition (condition-from (ak:load-accesskit-library :directory directory))))
       (ok (typep condition 'ak:accesskit-library-not-found))
       (ok (equal (ak:accesskit-platform) (ak:accesskit-library-not-found-platform condition)))
       (ok (equal (format nil "lib/~A/" (ak:accesskit-platform)) (ak:accesskit-library-not-found-overlay condition)))
       (let ((tried (ak:accesskit-library-not-found-tried condition)))
         (ok (and tried (every (lambda (file) (uiop:subpathp file directory)) tried))
             "with :DIRECTORY only that directory is searched"))
       (ok (search (ak:accesskit-platform) (princ-to-string condition))))
     (let ((names '()))
       (handler-case
           (handler-bind ((ak:accesskit-library-not-found
                            (lambda (condition)
                              (setf names (mapcar #'restart-name (compute-restarts condition))))))
             (ak:load-accesskit-library :directory directory))
         (error () nil))
       (ok (and (member 'use-value names) (member 'ak:retry names) (member 'continue names))))
     (ok (null (handler-bind ((ak:accesskit-library-not-found #'continue))
                 (ak:load-accesskit-library :directory directory)))
         "CONTINUE goes on without the library"))))

(deftest missing-library-use-value-and-retry
  (call-with-empty-directory
   (lambda (directory)
     (let ((path (ak:accesskit-library-path)) (searches 0))
       (ok (equal path (handler-bind ((ak:accesskit-library-not-found (lambda (condition) (use-value path condition))))
                         (ak:load-accesskit-library :directory directory)))
           "USE-VALUE takes a file")
       (ok (null (handler-bind ((ak:accesskit-library-not-found
                                  (lambda (condition)
                                    (if (< (incf searches) 3)
                                        (invoke-restart 'ak:retry)
                                        (continue condition)))))
                   (ak:load-accesskit-library :directory directory))))
       (ok (= 3 searches) "RETRY searches again")))))

(deftest a-second-library-file-is-refused
  (call-with-empty-directory
   (lambda (directory)
     (let* ((path (ak:accesskit-library-path))
            (copy (merge-pathnames (file-namestring path) directory)))
       (uiop:copy-file path copy)
       (let ((condition (condition-from (ak:load-accesskit-library :directory directory))))
         (ok (typep condition 'ak:accesskit-library-already-loaded))
         (ok (equal (truename path) (truename (ak:accesskit-library-already-loaded-loaded condition))))
         (ok (equal (truename copy) (truename (ak:accesskit-library-already-loaded-requested condition)))))
       (ok (equal path (ak:accesskit-library-path)) "the loaded one stays")))))

(deftest float-traps-are-masked-inside-the-wrapper
  (ok (equal '(1 2) (multiple-value-list (ak:with-accesskit-float-traps (values 1 2)))) "it returns every value")
  (ok (ak:with-accesskit-float-traps
        (setf *sink* (/ 1d0 *zero*))
        (setf *sink* (/ *zero* *zero*))
        t)
      "a division by zero inside is no error")
  (ok (condition-from (/ 1d0 *zero*)) "outside it is again"))
