(in-package #:cl-stack-accesskit/tests)

;;; Linux: AccessKit has no window there, and the client is a process of its own,
;;; atspi-client.py, over the accessibility bus of the session. A client is there while the
;;; property IsEnabled of the bus is true, as a screen reader sets it; none is started.

(defvar *last-window* 0)

(defun make-window ()
  (incf *last-window*))

(defun destroy-window (window)
  (declare (ignore window))
  nil)

(defun drain-messages ())

(defun client (&rest arguments)
  "What the client answers to the command ARGUMENTS: one Lisp value for each line."
  (multiple-value-bind (output errors code)
      (uiop:run-program (list* "/usr/bin/python3" (uiop:native-namestring (system-file "tests/atspi-client.py"))
                               (mapcar #'princ-to-string arguments))
                        :output :string :error-output :string :ignore-error-status t)
    (unless (eql 0 code)
      (error "The client failed at ~{~A~^ ~}: ~A" arguments errors))
    (with-standard-io-syntax
      (let ((*read-eval* nil))
        (with-input-from-string (in output)
          (loop for value = (read in nil in) until (eq value in) collect value))))))

(defvar *client-there-p* t
  "Whether the bus says that a client is there. The first test finds out.")

(defun client-comes ()
  (unless *client-there-p*
    (client "on")
    (setf *client-there-p* t)))

(defun client-goes ()
  (when *client-there-p*
    (client "off")
    (setf *client-there-p* nil)
    ;; The library hears of it a little later.
    (sleep 1/4)))

(defun wait-for (predicate &key (seconds 20))
  (loop with end = (+ (seconds) seconds)
        for value = (funcall predicate)
        when value return value
        when (> (seconds) end) return nil
        do (sleep 1/100)))

(defun call-with-window (function)
  (client-goes)
  (funcall function (make-window)))

(defmacro with-window ((window) &body body)
  `(call-with-window (lambda (,window) ,@body)))

(defun first-tree-error (window adapter)
  "The error of the tree function when the first client comes, or NIL."
  (declare (ignore window))
  (client-comes)
  (wait-for (lambda () (ak:accesskit-active-p adapter)))
  (condition-from (ak:update-accesskit-adapter adapter (constantly nil))))

(defun wake (window adapter)
  "A client comes, and gets the tree of ADAPTER. 0 when it does not."
  (let ((condition (first-tree-error window adapter)))
    (when condition (error condition))
    (if (ak:accesskit-active-p adapter) 1 0)))
