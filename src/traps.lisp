(in-package #:cl-stack-accesskit)

(defun call-with-accesskit-float-traps (thunk)
  "Call THUNK with the float traps :invalid, :divide-by-zero, :overflow and
:inexact masked, and return its values. AccessKit and UI Automation compute with them."
  (float-features:with-float-traps-masked (:invalid :divide-by-zero :overflow :inexact)
    (funcall thunk)))

(defmacro with-accesskit-float-traps (&body body)
  "Run BODY as CALL-WITH-ACCESSKIT-FLOAT-TRAPS does. The message loop of a window with an
adapter belongs inside: AccessKit computes with the numbers of the tree when a message
arrives, and a trap there leaves its state broken, for which it ends the process."
  `(call-with-accesskit-float-traps (lambda () ,@body)))
