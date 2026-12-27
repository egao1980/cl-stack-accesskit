(in-package #:cl-stack-accesskit/tests)

;;; A window of our own that is never shown, its message loop, and the UI
;;; Automation client in a second process (tests/uia-client.ps1). The window
;;; class has the system's own window procedure, so nothing here runs in Lisp
;;; when a message comes: what answers a client is the adapter.

(cffi:define-foreign-library user32 (:windows "user32.dll"))
(cffi:use-foreign-library user32)

(defconstant +ws-popup+ #x80000000)
(defconstant +wm-setfocus+ 7)
(defconstant +wm-killfocus+ 8)
(defconstant +sw-shownoactivate+ 4)

(defmacro user32 (name result &rest types-and-values)
  `(cffi:foreign-funcall ,name ,@types-and-values ,result))

(defmacro with-wide-string ((pointer string) &body body)
  `(cffi:with-foreign-string (,pointer ,string :encoding :utf-16le :null-terminated-p t) ,@body))

(defvar *class-registered* nil)

(defun ensure-window-class ()
  "The window class of the tests. WNDCLASSEXW is 80 bytes on 64-bit Windows."
  (unless *class-registered*
    (with-wide-string (name "cl-stack-accesskit-test")
      (cffi:with-foreign-object (class :uint8 80)
        (dotimes (index 80) (setf (cffi:mem-aref class :uint8 index) 0))
        (setf (cffi:mem-ref class :uint32 0) 80
              (cffi:mem-ref class :pointer 8) (cffi:foreign-symbol-pointer "DefWindowProcW")
              (cffi:mem-ref class :pointer 24) (user32 "GetModuleHandleW" :pointer :pointer (cffi:null-pointer))
              (cffi:mem-ref class :pointer 64) name)
        (when (zerop (user32 "RegisterClassExW" :uint16 :pointer class))
          (error "RegisterClassExW failed"))))
    (setf *class-registered* t)))

(defun make-window (&key (x 100))
  "A new window without a frame, 400 by 300 at X, 100, not visible: its handle, an
integer. Its styles (tool window, no activation) keep it off the task bar and
from taking the focus even when a case shows it."
  (ensure-window-class)
  (with-wide-string (name "cl-stack-accesskit-test")
    (with-wide-string (title "cl-stack-accesskit test window")
      (let ((window (user32 "CreateWindowExW" :pointer
                            :uint32 #x08000080 :pointer name :pointer title :uint32 +ws-popup+
                            :int x :int 100 :int 400 :int 300
                            :pointer (cffi:null-pointer) :pointer (cffi:null-pointer)
                            :pointer (user32 "GetModuleHandleW" :pointer :pointer (cffi:null-pointer))
                            :pointer (cffi:null-pointer))))
        (when (cffi:null-pointer-p window) (error "CreateWindowExW failed"))
        (cffi:pointer-address window)))))

(defun show-window (window)
  "Make WINDOW visible without activation. The cases that need it make it far
outside every screen."
  (user32 "ShowWindow" :int :pointer (cffi:make-pointer window) :int +sw-shownoactivate+))

(defun window-alive-p (window)
  (/= 0 (user32 "IsWindow" :int :pointer (cffi:make-pointer window))))

(defun destroy-window (window)
  "Destroy WINDOW when it is still there. True when this call did it."
  (and (window-alive-p window)
       (/= 0 (user32 "DestroyWindow" :int :pointer (cffi:make-pointer window)))))

(defun send-message (window message &optional (parameter 0))
  "SendMessageW to our own WINDOW, as the system does for a focus change. The
desktop's focus does not move."
  (user32 "SendMessageW" :int64 :pointer (cffi:make-pointer window) :uint32 message
          :uint64 0 :int64 parameter))

(defun wake (window &optional adapter)
  "Ask WINDOW for its UI Automation root, as Windows does for a client
(WM_GETOBJECT with UiaRootObjectId). This activates the adapter without a client."
  (declare (ignore adapter))
  (send-message window #x3D -25))

(defun first-tree-error (window adapter)
  "The error of the tree function when the first client comes, or NIL."
  (wake window)
  (ak:accesskit-adapter-last-error adapter))

(defun window-procedure (window)
  (user32 "GetWindowLongPtrW" :int64 :pointer (cffi:make-pointer window) :int -4))

(defun call-with-window (function)
  (let ((window (make-window)))
    (unwind-protect (funcall function window)
      (destroy-window window))))

(defmacro with-window ((window) &body body)
  `(call-with-window (lambda (,window) ,@body)))

;;; --- the message loop ---

(defun drain-messages ()
  "Dispatch what waits in this thread's queue."
  (cffi:with-foreign-object (message :uint8 48)
    (loop until (zerop (user32 "PeekMessageW" :int :pointer message :pointer (cffi:null-pointer)
                                                   :uint32 0 :uint32 0 :uint32 1))
          do (user32 "DispatchMessageW" :int64 :pointer message))))

(defun pump-until (predicate &key (seconds 20))
  "Run the message loop until PREDICATE is true or SECONDS have passed. What
PREDICATE answered last."
  (loop with end = (+ (seconds) seconds)
        for value = (funcall predicate)
        when (or value (> (seconds) end)) return value
        do ;; QS_ALLINPUT: wakes for a message of another process or after 5 ms.
           (user32 "MsgWaitForMultipleObjects" :uint32 :uint32 0 :pointer (cffi:null-pointer)
                                               :int 0 :uint32 5 :uint32 #x04FF)
           (drain-messages)))

;;; --- the client ---

(defstruct client process (lock (bt:make-lock "client")) (answers '()) reader)

(defvar *client* nil "The client of this run; one process serves every case.")

(defun start-client ()
  "The client can take the focus of its desktop, so there is none on a desktop that is not private."
  (desktop:require-private-desktop)
  (let* ((process (uiop:launch-program
                   (list "pwsh" "-NoProfile" "-File" (uiop:native-namestring (system-file "tests/uia-client.ps1")))
                   :input :stream :output :stream :external-format :utf-8))
         (client (make-client :process process)))
    (setf (client-reader client)
          (bt:make-thread
           (lambda ()
             (loop for line = (read-line (uiop:process-info-output process) nil)
                   do (bt:with-lock-held ((client-lock client))
                        (setf (client-answers client)
                              (append (client-answers client) (list (or line :end)))))
                   while line))
           :name "uia client answers"))
    client))

(defun client ()
  (or *client* (setf *client* (start-client))))

(defun stop-client ()
  (when *client*
    (close (uiop:process-info-input (client-process *client*)))
    (uiop:wait-process (client-process *client*))
    (bt:join-thread (client-reader *client*))
    (setf *client* nil)))

(defun send-command (&rest fields)
  "Send a command and do not wait: the answer is TAKE-ANSWER's."
  (let ((stream (uiop:process-info-input (client-process (client)))))
    (format stream "~{~A~^~C~}~%"
            (loop for (field . more) on fields
                  collect field
                  when more collect #\Tab))
    (finish-output stream)))

(defun take-answer (&key (seconds 40))
  "Run the message loop until the client answers: its value, or (:ERROR type)."
  (let* ((client (client))
         (line (pump-until (lambda ()
                             (bt:with-lock-held ((client-lock client))
                               (pop (client-answers client))))
                           :seconds seconds)))
    (cond ((null line) (error "The UI Automation client did not answer in ~D seconds." seconds))
          ((eq line :end) (error "The UI Automation client ended."))
          (t (let ((form (with-standard-io-syntax
                           (let ((*read-eval* nil)) (read-from-string line)))))
               (if (eq :ok (first form)) (second form) form))))))

(defun ask (&rest fields)
  (apply #'send-command fields)
  (take-answer))

(defun attach (window)
  (ask "attach" window (user32 "GetCurrentProcessId" :uint32)))

(defun element (id)
  "Find the element with the author id ID and keep it in the client under that name."
  (ask "find" id id))
