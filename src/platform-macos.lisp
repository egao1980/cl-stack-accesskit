(in-package #:cl-stack-accesskit)

;;; What the adapter needs of macOS, over accesskit_macos_subclassing_adapter, which gives
;;; the content view of an NSWindow the methods of NSAccessibility. All of it is for the
;;; main thread, where AppKit asks its questions too. See platform-windows.lisp.

(cffi:defcfun ("pthread_main_np" main-thread-p) (:boolean :int))

(cffi:defcfun ("objc_getClass" objc-class) :pointer (name :string))

(cffi:defcfun ("class_getName" class-name-of) :string (class :pointer))

(cffi:defcfun ("sel_registerName" selector) :pointer (name :string))

(cffi:defcfun ("objc_autoreleasePoolPush" pool-push) :pointer)

(cffi:defcfun ("objc_autoreleasePoolPop" pool-pop) :void (pool :pointer))

(defmacro send (object message &rest types-and-values)
  "Send MESSAGE, a string, to the Objective-C OBJECT; the last of TYPES-AND-VALUES is the type
of the result."
  `(cffi:foreign-funcall "objc_msgSend" :pointer ,object :pointer (selector ,message) ,@types-and-values))

(defmacro with-autorelease-pool (&body body)
  "BODY, after which the objects that AppKit and AccessKit left to the pool are released: a
Lisp caller has no pool around it. The float traps are masked: an error in the middle of
AppKit, such as when it starts, would leave its locks taken."
  (let ((pool (gensym "POOL")))
    `(with-accesskit-float-traps
       (let ((,pool (pool-push)))
         (unwind-protect (progn ,@body)
           (pool-pop ,pool))))))

(deftype window-handle ()
  "A pointer to an NSWindow."
  '(unsigned-byte 64))

(defun current-thread ()
  (bt:current-thread))

(defconstant +not-found+ (1- (expt 2 63))
  "NSNotFound.")

(defun window-exists-p (window)
  "True when WINDOW is a window of this application. The number is compared and never
followed, so any number may be asked."
  (with-autorelease-pool
    (let* ((application (send (objc-class "NSApplication") "sharedApplication" :pointer))
           (windows (send application "windows" :pointer)))
      (/= +not-found+ (send windows "indexOfObjectIdenticalTo:" :pointer (cffi:make-pointer window) :uint64)))))

(defun window-problem (window)
  "Why no adapter can be made for WINDOW here, a reason of ACCESSKIT-ADAPTER-ERROR, or NIL.
AccessKit ends the process on another thread and for a window without a content view."
  (cond ((not (main-thread-p)) :wrong-thread)
        ((not (window-exists-p window)) :no-window)
        ((cffi:null-pointer-p (send (cffi:make-pointer window) "contentView" :pointer)) :no-window)))

(defvar *forwarding-classes* '()
  "The names of the window classes that got AccessKit's focus forwarder.")

(defun forward-focus (window)
  "Give the class of WINDOW a method that answers the question for the focused element with
the answer of the content view: SDL leaves the keyboard focus on the window. Once for each
class; it cannot be taken back, so AppKit's own classes are left alone."
  (let ((name (class-name-of (send window "class" :pointer))))
    (unless (or (eql 0 (search "NS" name)) (member name *forwarding-classes* :test #'string=))
      (cl-stack-accesskit.ffi:accesskit-macos-add-focus-forwarder-to-window-class name)
      (push name *forwarding-classes*))))

(defun make-native-adapter (window userdata)
  (with-autorelease-pool
    (let ((window (cffi:make-pointer window)))
      (forward-focus window)
      (cl-stack-accesskit.ffi:accesskit-macos-subclassing-adapter-for-window
       window
       (cffi:callback tree-wanted) userdata
       (cffi:callback action-wanted) userdata))))

(defun raise-events (events)
  (unless (cffi:null-pointer-p events)
    (cl-stack-accesskit.ffi:accesskit-macos-queued-events-raise events)))

(defun update-native-adapter (native)
  "Let the library ask UPDATE-WANTED for the update, and raise the events of it."
  (with-autorelease-pool
    (raise-events (cl-stack-accesskit.ffi:accesskit-macos-subclassing-adapter-update-if-active
                   native (cffi:callback update-wanted) (cffi:null-pointer)))))

(defun free-native-adapter (native)
  (with-autorelease-pool
    (cl-stack-accesskit.ffi:accesskit-macos-subclassing-adapter-free native)))

(defun tell-window-focus (native focused-p)
  (with-autorelease-pool
    (raise-events (cl-stack-accesskit.ffi:accesskit-macos-subclassing-adapter-update-view-focus-state
                   native focused-p)))
  t)

(defun tell-window-bounds (native outer inner)
  "NIL: AppKit knows where the window is."
  (declare (ignore native outer inner))
  nil)
