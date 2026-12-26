(in-package #:cl-stack-accesskit)

;;; Finding and loading the AccessKit library. The last form of this file loads it
;;; when the system is loaded.

(defun accesskit-platform ()
  "The overlay pair of this Lisp, such as \"windows-amd64\" (asdf-native:host-pair)."
  (error "Not implemented: accesskit-platform"))

(defun accesskit-library-path ()
  "The truename of the AccessKit library this image loaded, or NIL."
  (error "Not implemented: accesskit-library-path"))

(defun load-accesskit-library (&key directory)
  "Load the AccessKit library and return its truename. Without DIRECTORY it is
searched in $CL_STACK_ACCESSKIT_NATIVE, native/ and lib/<os>-<arch>/ of the
system; with DIRECTORY only there. Signals ACCESSKIT-LIBRARY-NOT-FOUND with the
restarts USE-VALUE (a file), RETRY and CONTINUE (return NIL), and
ACCESSKIT-LIBRARY-ALREADY-LOADED for a file other than the loaded one."
  (declare (ignore directory))
  (error "Not implemented: load-accesskit-library"))
