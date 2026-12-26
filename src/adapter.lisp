(in-package #:cl-stack-accesskit)

;;; The adapter of a window, over accesskit_windows_subclassing_adapter. C calls Lisp
;;; at three places, the callbacks below. The two that run a function of the caller
;;; keep its errors from C: NOTE-ERROR.

(defclass accesskit-adapter ()
  ((window :initarg :window :reader accesskit-adapter-window
           :documentation "The window handle the adapter was made with.")
   (thread :initarg :thread :reader adapter-thread
           :documentation "Windows' number of the thread of the window.")
   (tree-function :initarg :tree-function :reader tree-function)
   (action-function :initarg :action-function :reader action-function)
   (error-function :initarg :error-function :reader error-function)
   (key :accessor adapter-key
        :documentation "The number in *ADAPTERS*, which the callbacks carry.")
   (native :accessor adapter-native :documentation "The adapter of the library.")
   (tree :initform nil :accessor adapter-tree
         :documentation "The TREE the library holds, or NIL while it has none.")
   (asked-p :initform nil :accessor asked-p
            :documentation "True once a client has asked for the tree.")
   (busy-p :initform nil :accessor busy-p
           :documentation "True while the tree function or the function of an update runs.")
   (freed-p :initform nil :accessor freed-p :reader accesskit-adapter-freed-p
            :documentation "True when the adapter was freed.")
   (last-error :initform nil :accessor last-error :reader accesskit-adapter-last-error
               :documentation "The last condition that an error in the tree or the action
function signalled while a client was served, or NIL."))
  (:documentation "Serves the accessibility tree of one window. Made by MAKE-ACCESSKIT-ADAPTER and freed by FREE-ACCESSKIT-ADAPTER, both on the window's thread."))

(defun accesskit-active-p (adapter)
  "True when a client asked for the tree of ADAPTER and ADAPTER is not freed. On any
thread."
  (and (asked-p adapter) (not (freed-p adapter))))

;;; --- windows and threads ---

(cffi:define-foreign-library user32
  (:windows "user32.dll"))

#+windows
(cffi:use-foreign-library user32)

(cffi:defcfun ("IsWindow" window-exists-p) (:boolean :int) (window :pointer))

(cffi:defcfun ("IsWindowVisible" window-visible-p) (:boolean :int) (window :pointer))

(cffi:defcfun ("GetWindowThreadProcessId" window-thread) :uint32
  (window :pointer)
  (process :pointer))

(cffi:defcfun ("GetCurrentThreadId" current-thread) :uint32)

(cffi:defcfun ("GetCurrentProcessId" current-process) :uint32)

(defun served-p (window)
  "True when an adapter that is not freed has WINDOW."
  (bt:with-lock-held (*lock*)
    (loop for adapter being the hash-values of *adapters*
          thereis (= window (accesskit-adapter-window adapter)))))

(defun window-problem (window)
  "Why no adapter can be made for WINDOW here, a reason of ACCESSKIT-ADAPTER-ERROR, or NIL."
  #-(and windows x86-64) (progn window :unsupported-platform)
  #+(and windows x86-64)
  (cffi:with-foreign-object (process :uint32)
    (let* ((pointer (cffi:make-pointer window))
           (thread (window-thread pointer process)))
      (cond ((zerop thread) :no-window)
            ((/= (current-process) (cffi:mem-ref process :uint32)) :other-process)
            ((/= (current-thread) thread) :wrong-thread)
            ((window-visible-p pointer) :window-visible)
            ((served-p window) :window-has-adapter)))))

(defun use-problem (adapter)
  "Why ADAPTER cannot be updated or freed here and now, or NIL."
  (cond ((/= (current-thread) (adapter-thread adapter)) :wrong-thread)
        ((freed-p adapter) :freed)
        ((busy-p adapter) :busy)))

(defun check-use (adapter)
  (let ((problem (use-problem adapter)))
    (when problem
      (error 'accesskit-adapter-error :reason problem :adapter adapter))))

(defmacro or-nothing (&body body)
  "The value of BODY, with the restart CONTINUE."
  `(restart-case (progn ,@body)
     (continue ()
       :report "Do nothing and return NIL."
       nil)))

;;; --- the functions of the caller ---

(defun call-busy (adapter function)
  "Call FUNCTION, a function of the caller that must not use ADAPTER."
  (setf (busy-p adapter) t)
  (unwind-protect (funcall function)
    (setf (busy-p adapter) nil)))

(defun whole-tree (adapter)
  "The checked CHANGE of what the tree function returns."
  (check-depth (read-tree (call-busy adapter (tree-function adapter)))))

(defun call-to-its-end (function left)
  "The value of FUNCTION. When it does not return but is left by a THROW or the like, a
restart, or the end of the thread, the value of LEFT, and that exit goes no further: an
exit over the frames of AccessKit leaves its state borrowed, and AccessKit ends the
process at the next message."
  (let ((value nil) (returned-p nil))
    (block stop
      (unwind-protect (setf value (funcall function)
                            returned-p t)
        (unless returned-p
          (return-from stop))))
    (if returned-p value (funcall left))))

(defun note-error (adapter condition where)
  "Keep CONDITION, from the function WHERE (:TREE or :ACTION), and tell the error
function. It returns whatever that function does: there is nobody left to tell."
  (setf (last-error adapter) condition)
  (when (error-function adapter)
    (call-to-its-end (lambda ()
                       (handler-case (funcall (error-function adapter) condition where)
                         (serious-condition () nil)))
                     (constantly nil))))

;;; --- callbacks ---

(defvar *ready-update* nil
  "The native update that is being sent, until the library takes it.")

(defun find-adapter (userdata)
  "The adapter whose number a callback carries, or NIL when it is freed."
  (bt:with-lock-held (*lock*)
    (gethash (cffi:pointer-address userdata) *adapters*)))

(defun take-request (request)
  "The plist of the native REQUEST, which is freed."
  (with-native (native request cl-stack-accesskit.ffi:accesskit-action-request-free :count :requests)
    (read-action-request native)))

(defun call-for-accesskit (userdata where function)
  "Call FUNCTION, for a callback that carries USERDATA and serves the function WHERE, with
the adapter or NIL when it is freed. Its value, or NIL after an error or any other exit,
which is noted. Every step is inside, the search of the adapter too: an interrupt for a
thread that waits in a foreign function runs at the first lock of the callback."
  (let ((adapter nil))
    (flet ((note (condition)
             (when adapter
               (note-error adapter condition where))
             nil))
      (call-to-its-end (lambda ()
                         (handler-case (funcall function (setf adapter (find-adapter userdata)))
                           (serious-condition (condition)
                             (note condition))))
                       (lambda ()
                         (setf adapter (find-adapter userdata))
                         (note (make-condition 'accesskit-adapter-error :reason :exit :adapter adapter)))))))

(defun native-tree (adapter)
  "The native update with the whole tree of ADAPTER, for the library."
  (let ((change (whole-tree adapter)))
    (with-native-update (update change)
      (setf (adapter-tree adapter) (commit-change change))
      (give update))))

(cffi:defcallback tree-wanted :pointer ((userdata :pointer))
  ;; A null pointer is no tree: the window looks empty until the next update.
  (let ((update (call-for-accesskit userdata :tree (lambda (adapter) (and adapter (native-tree adapter)))))
        (adapter (find-adapter userdata)))
    (when adapter
      (setf (asked-p adapter) t)
      (unless update
        (setf (adapter-tree adapter) nil)))
    (or update (cffi:null-pointer))))

(cffi:defcallback action-wanted :void ((request :pointer) (userdata :pointer))
  (call-for-accesskit userdata :action
                      (lambda (adapter)
                        (let ((plist (take-request request)))
                          (when adapter
                            (funcall (action-function adapter) plist))))))

(cffi:defcallback update-wanted :pointer ((userdata :pointer))
  (declare (ignore userdata))
  (give *ready-update*))

;;; --- the adapter ---

(defvar *last-key* 0
  "The number of the newest adapter. No number is used twice: a late callback finds
nothing instead of another adapter.")

(defun register (adapter)
  "Give ADAPTER a number no other had, and return it as the pointer callbacks carry."
  (bt:with-lock-held (*lock*)
    (setf (gethash (setf (adapter-key adapter) (incf *last-key*)) *adapters*) adapter)
    (cffi:make-pointer (adapter-key adapter))))

(defun unregister (adapter)
  "From now on callbacks for ADAPTER do nothing."
  (bt:with-lock-held (*lock*)
    (remhash (adapter-key adapter) *adapters*)))

(deftype function-name-or-function ()
  '(or function (and symbol (not null))))

(defun make-accesskit-adapter (window &key tree action error-function)
  "Serve the accessibility tree of WINDOW, a window handle (HWND) as an integer, of
this process and this thread, that was never visible. TREE is a function of no
arguments that returns the whole tree; it is called on this thread when the first
client comes. It must not dispatch messages nor move the focus of the window, or
AccessKit ends the process. ACTION is a function of a request plist; it is called on
threads of Windows. No exit from the two goes further than to AccessKit: an error, a
THROW, a restart outside of them, the end of the thread, SB-EXT:EXIT.
ERROR-FUNCTION, when given, gets the condition and :TREE or :ACTION for each; for an exit
that is no error the condition is an ACCESSKIT-ADAPTER-ERROR with the reason :EXIT.
Run the message loop of WINDOW inside WITH-ACCESSKIT-FLOAT-TRAPS. Signals
ACCESSKIT-ADAPTER-ERROR; its restart CONTINUE returns NIL."
  (check-type window (unsigned-byte 64))
  (check-type tree function-name-or-function)
  (check-type action function-name-or-function)
  (check-type error-function (or null function-name-or-function))
  (or-nothing
    (let ((problem (window-problem window)))
      (when problem
        (error 'accesskit-adapter-error :reason problem)))
    (let* ((adapter (make-instance 'accesskit-adapter :window window :thread (current-thread)
                                                      :tree-function tree :action-function action
                                                      :error-function error-function))
           (userdata (register adapter))
           (made-p nil))
      (unwind-protect
           (setf (adapter-native adapter)
                 (with-accesskit-float-traps
                   (cl-stack-accesskit.ffi:accesskit-windows-subclassing-adapter-new
                    (cffi:make-pointer window)
                    (cffi:callback tree-wanted) userdata
                    (cffi:callback action-wanted) userdata))
                 made-p t)
        (unless made-p
          (unregister adapter)))
      adapter)))

(defun send-change (adapter change)
  "Make the native update of CHANGE, put CHANGE into the table, send it, and raise the
events of it."
  (with-accesskit-float-traps
    (with-native-update (*ready-update* change)
      (setf (adapter-tree adapter) (commit-change change))
      (let ((events (cl-stack-accesskit.ffi:accesskit-windows-subclassing-adapter-update-if-active
                     (adapter-native adapter) (cffi:callback update-wanted) (cffi:null-pointer))))
        (unless (cffi:null-pointer-p events)
          (cl-stack-accesskit.ffi:accesskit-windows-queued-events-raise events))))))

(defun next-change (adapter function)
  "The checked CHANGE to send, or NIL: what FUNCTION returns, or the whole tree when the
library has none because the tree function failed."
  (if (adapter-tree adapter)
      (let ((update (call-busy adapter function)))
        (and update (check-depth (read-update update (adapter-tree adapter)))))
      (whole-tree adapter)))

(defun update-accesskit-adapter (adapter function)
  "When a client is there, call FUNCTION, which returns an update or NIL for no
change, and send the update. True when a client is there. FUNCTION is not called
otherwise, nor when the window is gone. When the client has no tree yet because the
tree function failed, the whole tree is sent and FUNCTION is not called.
The restart CONTINUE of its errors sends nothing and returns NIL."
  (or-nothing
    (check-use adapter)
    (when (and (asked-p adapter)
               (window-exists-p (cffi:make-pointer (accesskit-adapter-window adapter))))
      (let ((change (next-change adapter function)))
        (when change
          (send-change adapter change)))
      t)))

(defun free-accesskit-adapter (adapter)
  "Free ADAPTER: T. NIL when it is freed already. On the window's thread, and before the
window is destroyed: between the two a client that asks for the place of an element ends
the process. Freeing after the window is destroyed works too, for a window that went by
itself."
  (or-nothing
    (unless (freed-p adapter)
      (check-use adapter)
      (unregister adapter)
      (setf (freed-p adapter) t)
      (with-accesskit-float-traps
        (cl-stack-accesskit.ffi:accesskit-windows-subclassing-adapter-free (adapter-native adapter)))
      t)))

(defmacro with-accesskit-adapter ((variable window &rest options) &body body)
  "BODY with VARIABLE bound to a new adapter for WINDOW, made with OPTIONS as
MAKE-ACCESSKIT-ADAPTER takes them, and freed on every exit. Returns BODY's values. BODY
must not destroy WINDOW: see FREE-ACCESSKIT-ADAPTER."
  `(let ((,variable (make-accesskit-adapter ,window ,@options)))
     (unwind-protect (progn ,@body)
       (when ,variable (free-accesskit-adapter ,variable)))))
