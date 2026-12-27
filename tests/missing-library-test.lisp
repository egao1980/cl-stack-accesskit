(in-package #:cl-stack-accesskit/tests)

;;; The package without its library, on a platform that has one: a copy of the sources in
;;; an empty directory, loaded by a new Lisp, which runs cl-stack-accesskit/unsupported-tests.

(defun copy-without-library (directory)
  "Copy the package and its unsupported tests, but no library, to DIRECTORY."
  (dolist (file (list* (system-file "cl-stack-accesskit.asd") (system-file "tests/unsupported-test.lisp")
                       (uiop:directory-files (system-file "src/") "*.lisp")))
    (let ((copy (merge-pathnames (uiop:enough-pathname file (system-file "")) directory)))
      (ensure-directories-exist copy)
      (uiop:copy-file file copy))))

(defun run-without-library (directory)
  "Run the unsupported tests of the copy in DIRECTORY in a new Lisp, then give it the library
of this image. Its output as lines, and its exit code. A line SAID names a condition of
loading the package, LATER the reason for no adapter once the library is there."
  (let ((here (uiop:native-namestring directory))
        (this (uiop:native-namestring (asdf:system-source-directory "cl-stack-accesskit"))))
    (uiop:with-temporary-file (:stream out :pathname file :type "lisp")
      (with-standard-io-syntax
          (format out "(require :asdf)
(setf (uiop:getenv \"ASDF_OUTPUT_TRANSLATIONS\") ~S)
(asdf:initialize-output-translations)
(asdf:initialize-source-registry '~S)~%"
                  ;; the files compiled from the copy go with it
                  (prin1-to-string `(:output-translations (,here ,here) :inherit-configuration))
                  (subst here this (child-registry) :test #'equal))
        (format out "(defun say (condition)
  (format t \"~~&SAID ~~A~~%\" (symbol-name (type-of condition)))
  (if (typep condition 'warning) (muffle-warning condition) (continue condition)))
(handler-bind ((warning #'muffle-warning))
  (asdf:load-systems \"asdf-native\" \"cffi\" \"bordeaux-threads\" \"float-features\" \"rove\"))
(handler-bind (((or error (and warning (not style-warning))) #'say))
  (asdf:load-system \"cl-stack-accesskit\"))
(asdf:load-system \"cl-stack-accesskit/unsupported-tests\")
(defvar *passed* (rove:run \"cl-stack-accesskit/unsupported-tests\"))
(cl-stack-accesskit:load-accesskit-library :directory ~S)
(format t \"~~&LATER ~~S~~%\"
        (handler-case (cl-stack-accesskit:with-accesskit-adapter (adapter 1 :tree #'list :action #'list) nil)
          (cl-stack-accesskit:accesskit-adapter-error (condition)
            (cl-stack-accesskit:accesskit-adapter-error-reason condition))))
(uiop:quit (if *passed* 0 1))~%"
                (uiop:native-namestring (uiop:pathname-directory-pathname (ak:accesskit-library-path)))))
      (finish-output out)
      (close out)
      (multiple-value-bind (lines errors exit)
          (uiop:run-program (list (uiop:native-namestring sb-ext:*runtime-pathname*)
                                  "--core" (uiop:native-namestring sb-ext:*core-pathname*)
                                  "--noinform" "--no-sysinit" "--no-userinit" "--disable-debugger"
                                  "--load" (uiop:native-namestring file))
                            :output :lines :error-output :output :ignore-error-status t)
        (declare (ignore errors))
        (values (mapcar (lambda (line) (string-right-trim '(#\Return) line)) lines) exit)))))

(deftest the-package-without-its-library
  (call-with-empty-directory
   (lambda (directory)
     (copy-without-library directory)
     (multiple-value-bind (lines exit) (run-without-library directory)
       (flet ((after (word)
                (loop for line in lines
                      when (prefix-p word line) collect (subseq line (length word)))))
         (ok (eql 0 exit) "its tests pass")
         (unless (eql 0 exit)
           (format t "~&~{~A~%~}" (last lines 60)))
         (ok (equal (if (uiop:os-windows-p) '("ACCESSKIT-LIBRARY-NOT-FOUND") '()) (after "SAID "))
             "loading says so on Windows, and nothing elsewhere")
         (ok (and (after "LATER ") (not (equal '(":LIBRARY-MISSING") (after "LATER "))))
             "a library that is loaded later serves"))))))
