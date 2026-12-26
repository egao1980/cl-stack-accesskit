(in-package #:cl-stack-accesskit)

(defun call-with-accesskit-float-traps (thunk)
  "Call THUNK with the float traps :invalid, :divide-by-zero, :overflow and
:inexact masked, and return its values. AccessKit and UI Automation compute with them."
  (declare (ignore thunk))
  (error "Not implemented: call-with-accesskit-float-traps"))

(defmacro with-accesskit-float-traps (&body body)
  "Run BODY as CALL-WITH-ACCESSKIT-FLOAT-TRAPS does."
  `(call-with-accesskit-float-traps (lambda () ,@body)))
