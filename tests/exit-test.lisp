(in-package #:cl-stack-accesskit/tests)

;;; Findings of the review of slice UI5 that need a window of Windows: every exit from the
;;; functions of the caller (H7), and numbers in the message loop (M1).

(defun exhaust-the-stack (n)
  (+ n (exhaust-the-stack (1+ n))))

(defun abort-by-interrupt ()
  "What a developer does in a REPL: another thread interrupts this one with ABORT."
  (let ((thread (bt:current-thread)))
    (bt:make-thread (lambda () (bt:interrupt-thread thread #'abort)))
    (loop repeat 500 do (sleep 1/100))))

(defun left-by (leave &optional (error-function #'list))
  "Serve a window whose tree function is left by LEAVE when the first client comes: what
WAKE does then, what the last error is, where the error function heard of it, and, after
more messages, what an update answers once the tree function works."
  (let ((broken t) (heard '()))
    (with-window (window)
      (ak:with-accesskit-adapter (adapter window :tree (lambda () (if broken (funcall leave) (form-tree)))
                                                 :action #'list
                                                 :error-function (lambda (condition where)
                                                                   (push where heard)
                                                                   (funcall error-function condition where)))
        (let ((arrived (catch 'out
                         (with-simple-restart (abort "Leave the message.")
                           (handler-case (progn (wake window) :returned)
                             (serious-condition () :signalled)))))
              (last-error (ak:accesskit-adapter-last-error adapter)))
          (wake window)
          (send-message window +wm-setfocus+)
          (send-message window +wm-killfocus+)
          (setf broken nil)
          (list arrived
                (typecase last-error
                  (ak:accesskit-adapter-error (ak:accesskit-adapter-error-reason last-error))
                  (storage-condition :storage)
                  (error (princ-to-string last-error)))
                heard
                (ak:update-accesskit-adapter adapter (constantly nil))
                (quiet-counts-p)))))))

(defun left-in-a-thread (leave)
  "LEFT-BY on a thread that LEAVE may end."
  (bt:join-thread (bt:make-thread (lambda () (left-by leave)))))

(defun interrupted-while-it-waits ()
  "This thread waits for messages in a foreign function and is interrupted with ABORT; the
interrupt runs when a client's question calls into Lisp. What the wait does, the reason
of the last error, and what an update answers after more messages."
  (with-window (window)
    (ak:with-accesskit-adapter (adapter window :tree #'form-tree :action #'list)
      (let* ((thread (bt:current-thread))
             (other (bt:make-thread (lambda ()
                                      (sleep 1/2)
                                      (bt:interrupt-thread thread #'abort)
                                      (sleep 1/2)
                                      (wake window)
                                      ;; WM_NULL, so that the wait ends.
                                      (user32 "PostMessageW" :int :pointer (cffi:make-pointer window) :uint32 0
                                              :uint64 0 :int64 0))))
             (waited (with-simple-restart (abort "Leave the wait.")
                       (cffi:with-foreign-object (message :uint8 48)
                         (user32 "GetMessageW" :int :pointer message :pointer (cffi:null-pointer) :uint32 0 :uint32 0))
                       :returned)))
        (bt:join-thread other)
        (wake window)
        (send-message window +wm-setfocus+)
        (list waited
              (let ((last-error (ak:accesskit-adapter-last-error adapter)))
                (and last-error (ak:accesskit-adapter-error-reason last-error)))
              (ak:accesskit-active-p adapter)
              (ak:update-accesskit-adapter adapter (constantly nil)))))))

#+sbcl
(deftest-parametrize every-exit-from-the-tree-function-comes-back-to-accesskit
    ((form reason)
     :ids ("throw" "stack" "interrupt" "thread" "exit" "error-function")
     ('(left-by (lambda () (throw 'out :thrown))) :exit)
     ('(left-by (lambda () (exhaust-the-stack 0))) :storage)
     ('(left-by #'abort-by-interrupt) :exit)
     ('(left-in-a-thread #'sb-thread:abort-thread) :exit)
     ('(left-by #'sb-ext:exit) :exit)
     ('(left-by (lambda () (error "no tree")) (lambda (condition where) (throw 'out (list condition where)))) "no tree"))
  (let ((value (child-value form)))
    (ok (equal (list :returned reason '(:tree) t t) value) (princ-to-string value))))

#+sbcl
(deftest an-interrupt-that-meets-a-client-comes-back-to-accesskit
  (let ((value (child-value '(interrupted-while-it-waits))))
    (ok (equal '(:returned :exit t t) value) (princ-to-string value))))

#+sbcl
(deftest messages-inside-the-float-traps-macro-bear-any-number
  (ok (eq :lives (child-value '(with-form-adapter (adapter window :tree #'extreme-tree :action #'list)
                                (ak:with-accesskit-float-traps
                                  (wake window)
                                  (send-message window +wm-setfocus+)
                                  (send-message window +wm-killfocus+))
                                (and (null (ak:accesskit-adapter-last-error adapter)) :lives))))))
