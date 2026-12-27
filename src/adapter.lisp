(in-package #:cl-stack-accesskit)

;;; The adapter of a window. What differs between the platforms is in platform-*.lisp. C
;;; calls Lisp at the callbacks below. Those that run a function of the caller keep its
;;; errors from C: NOTE-ERROR.
;;;
;;; Windows and macOS ask for the tree on the adapter's thread, and the caller's tree
;;; function runs then. AccessKit on Linux asks on a thread of its own, on which nothing of
;;; the program may be read: the answer is "nothing yet" (TREE-OWED), and the whole tree goes
;;; with the next update. Clients come and go there. Each coming is an ACTIVATION with a
;;; number, and an update made for an earlier one never reaches the library: without the
;;; tree's root in it AccessKit would end the process.

(defclass accesskit-adapter ()
  ((window :initarg :window :reader accesskit-adapter-window
           :documentation "The window handle the adapter was made with.")
   (thread :initarg :thread :reader adapter-thread
           :documentation "The thread that made the adapter, as CURRENT-THREAD answers it.")
   (tree-function :initarg :tree-function :reader tree-function)
   (action-function :initarg :action-function :reader action-function)
   (wanted-function :initarg :wanted-function :initform nil :reader wanted-function)
   (error-function :initarg :error-function :reader error-function)
   (key :accessor adapter-key
        :documentation "The number in *ADAPTERS*, which the callbacks carry.")
   (native :accessor adapter-native :documentation "The adapter of the library.")
   (tree :initform nil :accessor adapter-tree
         :documentation "The TREE the library holds, or NIL while it has none.")
   (asked-p :initform nil :accessor asked-p
            :documentation "True once a client has asked for the tree, on Linux until the last one leaves.")
   (activation :initform 0 :accessor activation
               :documentation "How often TREE-OWED was called. *LOCK* guards it.")
   (tree-activation :initform 0 :accessor tree-activation
                    :documentation "The ACTIVATION for which TREE was sent.")
   (busy-p :initform nil :accessor busy-p
           :documentation "True while a function of the caller runs that must not use the adapter.")
   (freed-p :initform nil :accessor freed-p :reader accesskit-adapter-freed-p
            :documentation "True when the adapter was freed.")
   (last-error :initform nil :accessor last-error :reader accesskit-adapter-last-error
               :documentation "The last condition that an error in the tree, the action or the
wanted function signalled while a client was served, or NIL."))
  (:documentation "Serves the accessibility tree of one window. Made by MAKE-ACCESSKIT-ADAPTER and freed by FREE-ACCESSKIT-ADAPTER, both on the same thread, that of the window."))

(defun accesskit-active-p (adapter)
  "True when a client asked for the tree of ADAPTER and ADAPTER is not freed. On Linux it is
false again when no client is left; the other systems do not tell. On any thread."
  (and (asked-p adapter) (not (freed-p adapter))))

;;; --- windows and threads ---

(defun served-p (window)
  "True when an adapter that is not freed has WINDOW."
  (and window
       (bt:with-lock-held (*lock*)
         (loop for adapter being the hash-values of *adapters*
               thereis (eql window (accesskit-adapter-window adapter))))))

(defun use-problem (adapter)
  "Why ADAPTER cannot be updated or freed here and now, or NIL."
  (cond ((not (eql (current-thread) (adapter-thread adapter))) :wrong-thread)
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
  "Keep CONDITION, from the function WHERE (:TREE, :ACTION or :WANTED), and tell the error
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

(defvar *ready-change* nil
  "The CHANGE that *READY-UPDATE* was made of.")

(defvar *sending-adapter* nil
  "The adapter that is sending *READY-UPDATE*.")

(defvar *sending-activation* 0
  "The ACTIVATION that *READY-UPDATE* was made for.")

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

;; For a library that asks on a thread of its own. The null pointer says "nothing yet"; the
;; next update has the whole tree. The number is counted before the library takes the answer,
;; so an update it asks for afterwards finds it.
(cffi:defcallback tree-owed :pointer ((userdata :pointer))
  (call-for-accesskit userdata :wanted
                      (lambda (adapter)
                        (when adapter
                          (bt:with-lock-held (*lock*)
                            (incf (activation adapter))
                            (setf (asked-p adapter) t))
                          (when (wanted-function adapter)
                            (funcall (wanted-function adapter))))))
  (cffi:null-pointer))

(cffi:defcallback client-gone :void ((userdata :pointer))
  (let ((adapter (find-adapter userdata)))
    (when adapter
      (bt:with-lock-held (*lock*)
        (setf (asked-p adapter) nil)))))

(cffi:defcallback action-wanted :void ((request :pointer) (userdata :pointer))
  (call-for-accesskit userdata :action
                      (lambda (adapter)
                        (let ((plist (take-request request)))
                          (when adapter
                            (flet ((act ()
                                     (funcall (action-function adapter) plist)))
                              ;; On the adapter's own thread, as on macOS, the client's
                              ;; question is on the stack, with AccessKit in the middle of it.
                              (if (eql (current-thread) (adapter-thread adapter))
                                  (call-busy adapter #'act)
                                  (act))))))))

(defun root-alone (root)
  "A native update with a whole tree of one window with the id ROOT, for the library."
  (with-native-update (update (read-tree (list :root root :nodes (list (list :id root :role :window)))))
    (give update)))

(cffi:defcallback update-wanted :pointer ((userdata :pointer))
  (declare (ignore userdata))
  ;; When another client came since the update was made, the library may have no tree, and
  ;; an update without one would end the process: it gets the root alone, and
  ;; UPDATE-ACCESSKIT-ADAPTER sends the whole tree after it.
  (cond ((= *sending-activation*
            (bt:with-lock-held (*lock*) (activation *sending-adapter*)))
         (setf (adapter-tree *sending-adapter*) (commit-change *ready-change*)
               (tree-activation *sending-adapter*) *sending-activation*)
         (give *ready-update*))
        (t (root-alone (tree-root (change-tree *ready-change*))))))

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

(defun make-accesskit-adapter (window &key tree action wanted error-function)
  "Serve the accessibility tree of WINDOW, of this process and this thread. WINDOW is an
integer: on Windows the handle (HWND) of a window that was never visible; on macOS the
pointer of an NSWindow with a content view, on the main thread; on Linux any number that
names the window, or NIL.

TREE is a function of no arguments that returns the whole tree, called on this thread: on
Windows and macOS when the first client comes, on Linux inside UPDATE-ACCESSKIT-ADAPTER. It
must not dispatch messages nor move the focus of the window, or AccessKit ends the process.

WANTED, when given, is a function of no arguments that says a client came and waits for
UPDATE-ACCESSKIT-ADAPTER to send the tree. Only Linux calls it, on a thread of AccessKit:
wake the thread of the adapter and return.

ACTION is a function of a request plist. It is called on a thread of Windows or, on Linux,
of AccessKit; on macOS on this thread, inside the question of the client, where ADAPTER
cannot be used (:BUSY). Queue the request and return.

No exit from the three goes further than to AccessKit: an error, a THROW, a restart outside
of them, the end of the thread, SB-EXT:EXIT. ERROR-FUNCTION, when given, gets the condition
and :TREE, :ACTION or :WANTED for each; for an exit that is no error the condition is an
ACCESSKIT-ADAPTER-ERROR with the reason :EXIT. An error of TREE inside
UPDATE-ACCESSKIT-ADAPTER is that function's own.

Run the message loop of WINDOW inside WITH-ACCESSKIT-FLOAT-TRAPS. Signals
ACCESSKIT-ADAPTER-ERROR, with the reason :LIBRARY-MISSING where no library is loaded and
:UNSUPPORTED-PLATFORM where AccessKit has none; its restart CONTINUE returns NIL."
  (check-type window window-handle)
  (check-type tree function-name-or-function)
  (check-type action function-name-or-function)
  (check-type wanted (or null function-name-or-function))
  (check-type error-function (or null function-name-or-function))
  (or-nothing
    (let ((problem (or (library-problem)
                       (window-problem window)
                       (and (served-p window) :window-has-adapter))))
      (when problem
        (error 'accesskit-adapter-error :reason problem)))
    (let* ((adapter (make-instance 'accesskit-adapter :window window :thread (current-thread)
                                                      :tree-function tree :action-function action
                                                      :wanted-function wanted
                                                      :error-function error-function))
           (userdata (register adapter))
           (made-p nil))
      (unwind-protect
           (setf (adapter-native adapter)
                 (with-accesskit-float-traps
                   (make-native-adapter window userdata))
                 made-p t)
        (unless made-p
          (unregister adapter)))
      adapter)))

(defun send-change (adapter change activation)
  "Make the native update of CHANGE and send it. True when the library took it: not when no
client is left, nor when one came after ACTIVATION."
  (with-accesskit-float-traps
    (with-native-update (*ready-update* change)
      (let ((*ready-change* change)
            (*sending-adapter* adapter)
            (*sending-activation* activation))
        (update-native-adapter (adapter-native adapter))
        (null *ready-update*)))))

(defun next-change (adapter function activation)
  "The checked CHANGE to send, or NIL: what FUNCTION returns, or the whole tree when the
library has none, because the tree function failed or since ACTIVATION."
  (unless (= activation (tree-activation adapter))
    (setf (adapter-tree adapter) nil))
  (if (adapter-tree adapter)
      (let ((update (call-busy adapter function)))
        (and update (check-depth (read-update update (adapter-tree adapter)))))
      (whole-tree adapter)))

(defun update-accesskit-adapter (adapter function)
  "When a client is there, call FUNCTION, which returns an update or NIL for no
change, and send the update. True when a client is there. FUNCTION is not called
otherwise, nor when the window is gone. When the client has no tree yet, because the
tree function failed or on Linux because it has just come, the whole tree is sent and
FUNCTION is not called.
The restart CONTINUE of its errors sends nothing and returns NIL."
  (or-nothing
    (check-use adapter)
    (loop
      (multiple-value-bind (asked-p activation)
          (bt:with-lock-held (*lock*) (values (asked-p adapter) (activation adapter)))
        (unless (and asked-p (window-exists-p (accesskit-adapter-window adapter)))
          (return nil))
        (let ((change (next-change adapter function activation)))
          ;; Not taken: the client has gone, or another came and is served in the next round.
          (when (or (null change) (send-change adapter change activation))
            (return t))
          (when (= activation (bt:with-lock-held (*lock*) (activation adapter)))
            (return nil)))))))

(defun update-accesskit-window-focus (adapter focused-p)
  "Tell ADAPTER whether its window has the keyboard focus: without it no element of the
window is focused for a client. To be called at every change, and once after the adapter
is made when the window has the focus already, whether or not a client is there. T; NIL on
Windows, where the adapter sees it by itself and nothing is done."
  (or-nothing
    (check-use adapter)
    (with-accesskit-float-traps
      (tell-window-focus (adapter-native adapter) (and focused-p t)))))

(defun update-accesskit-window-bounds (adapter outer inner)
  "Tell ADAPTER where its window is on the screen, in pixels: OUTER with and INNER without the
frame, each (x0 y0 x1 y1). To be called when the window moves or changes its size, whether or
not a client is there, and only under X11: a program under Wayland does not know the place.
T; NIL on Windows and macOS, which know it, and nothing is done."
  (or-nothing
    (check-use adapter)
    (flet ((bounds (name value)
             (let ((*property* name))
               (read-value :rect value))))
      (let ((outer (bounds :outer outer))
            (inner (bounds :inner inner)))
        (with-accesskit-float-traps
          (tell-window-bounds (adapter-native adapter) outer inner))))))

(defun free-accesskit-adapter (adapter)
  "Free ADAPTER: T. NIL when it is freed already. On the thread that made it, and before the
window is destroyed: on Windows a client that asks between the two for the place of an
element ends the process. Freeing after the window is destroyed works too, for a window that
went by itself. A call that AccessKit makes later, from another thread, does nothing."
  (or-nothing
    (unless (freed-p adapter)
      (check-use adapter)
      (unregister adapter)
      (setf (freed-p adapter) t)
      (with-accesskit-float-traps
        (free-native-adapter (adapter-native adapter)))
      t)))

(defmacro with-accesskit-adapter ((variable window &rest options) &body body)
  "BODY with VARIABLE bound to a new adapter for WINDOW, made with OPTIONS as
MAKE-ACCESSKIT-ADAPTER takes them, and freed on every exit. Returns BODY's values. BODY
must not destroy WINDOW: see FREE-ACCESSKIT-ADAPTER."
  `(let ((,variable (make-accesskit-adapter ,window ,@options)))
     (unwind-protect (progn ,@body)
       (when ,variable (free-accesskit-adapter ,variable)))))
