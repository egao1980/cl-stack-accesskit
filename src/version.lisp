(in-package #:cl-stack-accesskit)

(defun library-version ()
  "What cl_stack_accesskit_version of the loaded library answers, or \"unknown\" when
it has no such function. The build script adds it: AccessKit has none of its own."
  (let ((function (cffi:foreign-symbol-pointer "cl_stack_accesskit_version")))
    (if function
        (cffi:foreign-string-to-lisp (cffi:foreign-funcall-pointer function () :pointer))
        "unknown")))

(defun check-accesskit-version (&optional (expected (cl-stack-accesskit.ffi:accesskit-header-version)))
  "The version of the loaded library when it equals EXPECTED (default: the version
of the header the bindings were generated from). Else ACCESSKIT-VERSION-MISMATCH,
with the restart CONTINUE (return the library's version)."
  (let ((actual (library-version)))
    (unless (string= expected actual)
      (restart-case (error 'accesskit-version-mismatch :expected expected :actual actual)
        (continue ()
          :report "Use the loaded AccessKit library.")))
    actual))

;; At ASDF load. After CONTINUE from ACCESSKIT-LIBRARY-NOT-FOUND there is no
;; library to ask.
(when (accesskit-library-path)
  (check-accesskit-version))
