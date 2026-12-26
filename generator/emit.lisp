(in-package #:cl-stack-accesskit.generator)

;;; Writing the bindings.

(defun include-directory ()
  "vendor/accesskit/include/ of the system."
  (error "Not implemented: include-directory"))

(defun bindings-file ()
  "src/bindings.lisp of the system."
  (error "Not implemented: bindings-file"))

(defun bound-headers ()
  "The names of the headers the bindings are made from: (\"accesskit.h\")."
  (error "Not implemented: bound-headers"))

(defun generate-bindings (&key (stream *standard-output*) include-directory headers version)
  "Write the bindings for HEADERS (default: BOUND-HEADERS) in INCLUDE-DIRECTORY to
STREAM. VERSION is what ACCESSKIT-HEADER-VERSION will answer (default: the first
three numbers of the version of cl-stack-accesskit). An error for anything in the
header the rules do not cover; nothing is written then."
  (declare (ignore stream include-directory headers version))
  (error "Not implemented: generate-bindings"))

(defun write-bindings-file ()
  "Write BINDINGS-FILE anew."
  (error "Not implemented: write-bindings-file"))
