(in-package #:cl-stack-accesskit)

;;; The library against the bindings. The last form of this file checks when the
;;; system is loaded, if a library is loaded.

(defun check-accesskit-version (&optional expected)
  "The version of the loaded library, as its function cl_stack_accesskit_version
says it, or \"unknown\" when it has none. When it is not EXPECTED (default: the
version the bindings were made from) signal ACCESSKIT-VERSION-MISMATCH; the
restart CONTINUE returns the version all the same."
  (declare (ignore expected))
  (error "Not implemented: check-accesskit-version"))
