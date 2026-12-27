(defpackage #:cl-stack-accesskit/unsupported-tests
  (:use #:cl #:rove)
  (:local-nicknames (#:ak #:cl-stack-accesskit)))

(in-package #:cl-stack-accesskit/unsupported-tests)

;;; A platform without a library, such as linux-arm64: the package is loaded and says so.

(defun make-one ()
  (ak:make-accesskit-adapter 1 :tree #'list :action #'list))

(deftest the-package-loads-without-a-library
  (ok (null (ak:accesskit-library-path)))
  (ok (stringp (ak:accesskit-platform)))
  (ok (ak:accesskit-roles) "the words are there"))

(defun expected-reason ()
  "The reason on this platform when no library is loaded."
  (if (member (ak:accesskit-platform) '("windows-amd64" "darwin-arm64" "linux-amd64") :test #'equal)
      :library-missing
      :unsupported-platform))

(deftest no-adapter-can-be-made-and-the-condition-says-why
  (let ((condition (handler-case (make-one)
                     (error (condition) condition))))
    (ok (typep condition 'ak:accesskit-adapter-error))
    (ok (eq (expected-reason) (ak:accesskit-adapter-error-reason condition)))
    (ok (search (symbol-name (expected-reason)) (princ-to-string condition))))
  (ok (null (handler-bind ((ak:accesskit-adapter-error #'continue)) (make-one))) "CONTINUE goes on without one")
  (ok (null (handler-bind ((ak:accesskit-adapter-error #'continue))
              (ak:with-accesskit-adapter (adapter 1 :tree #'list :action #'list)
                adapter)))
      "and so does WITH-ACCESSKIT-ADAPTER")
  (ok (eql 0 (getf (ak:accesskit-live-counts) :adapters))))

(deftest a-library-that-is-asked-for-is-missing
  (let ((condition (handler-case (ak:load-accesskit-library)
                     (error (condition) condition))))
    (ok (typep condition 'ak:accesskit-library-not-found))
    (ok (equal (ak:accesskit-platform) (ak:accesskit-library-not-found-platform condition)))))

(deftest the-functions-that-need-the-library-say-that-it-is-missing
  (let ((tree '(:root 1 :focus 1 :nodes ((:id 1 :role :window :label "Notes")))))
    (ok (typep (handler-case (ak:accesskit-tree-debug tree)
                 (error (condition) condition))
               'ak:accesskit-library-not-found))
    (ok (null (handler-bind ((ak:accesskit-library-not-found #'continue)) (ak:accesskit-tree-debug tree)))
        "CONTINUE goes on without it"))
  (ok (typep (handler-case (ak:check-accesskit-version)
               (error (condition) condition))
             'ak:accesskit-error))
  (ok (eql 7 (ak:with-accesskit-float-traps 7)))
  (ok (every #'zerop (remove-if-not #'integerp (ak:accesskit-live-counts))) "nothing native was made"))

(defun conditions-of-a-load ()
  "What a new Lisp says that loads the package: a line for each warning, with its type, and
LOADED at the end."
  (uiop:with-temporary-file (:stream out :pathname file :type "lisp")
    (with-standard-io-syntax
        (format out "(require :asdf)~%(asdf:initialize-source-registry '~S)~%"
                `(:source-registry
                  ,@(loop for directory in (remove-duplicates
                                            (loop for name in (asdf:already-loaded-systems)
                                                  for system = (asdf:registered-system name)
                                                  for directory = (and system (asdf:system-source-directory system))
                                                  when directory collect (uiop:native-namestring directory))
                                            :test #'string-equal)
                          collect `(:directory ,directory))
                  :ignore-inherited-configuration))
      (write-string "(handler-bind ((warning (lambda (warning)
                          (format t \"~&SAID ~S ~A~%\" (type-of warning) warning)
                          (muffle-warning warning))))
  (asdf:load-system \"cl-stack-accesskit\"))
(format t \"~&LOADED~%\")
(uiop:quit 0)" out))
    (finish-output out)
    (close out)
    (remove-if-not (lambda (line) (or (uiop:string-prefix-p "SAID " line) (equal "LOADED" line)))
                   (uiop:run-program (list (uiop:native-namestring sb-ext:*runtime-pathname*)
                                           "--core" (uiop:native-namestring sb-ext:*core-pathname*)
                                           "--noinform" "--no-sysinit" "--no-userinit" "--disable-debugger"
                                           "--load" (uiop:native-namestring file))
                                     :output :lines :error-output :output :ignore-error-status t))))

(deftest loading-without-the-library-says-nothing
  (if (uiop:os-windows-p)
      (skip "on Windows the library belongs to the package: loading signals ACCESSKIT-LIBRARY-NOT-FOUND")
      (progn
        ;; The first may compile; the second is what a program sees.
        (conditions-of-a-load)
        (ok (equal '("LOADED") (conditions-of-a-load))))))
