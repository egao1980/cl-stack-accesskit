(in-package #:cl-stack-accesskit/tests)

;;; macOS: a window of our own that is never shown, and the questions of NSAccessibility
;;; sent to it from this process. A client in another process needs a permission that nobody
;;; may grant on a person's Mac, so none runs. NSApplication gets no activation policy: no
;;; icon in the Dock, no menu, and the focus stays where it is.

(cffi:defcfun ("pthread_main_np" main-thread-p) (:boolean :int))

(defun objc-class (name)
  (cffi:foreign-funcall "objc_getClass" :string name :pointer))

(defun selector (name)
  (cffi:foreign-funcall "sel_registerName" :string name :pointer))

(defmacro send (object message &rest types-and-values)
  `(ak:with-accesskit-float-traps
     (cffi:foreign-funcall "objc_msgSend" :pointer ,object :pointer (selector ,message) ,@types-and-values)))

(defmacro with-pool (&body body)
  "BODY in an autorelease pool, with the float traps masked: AppKit computes with them."
  (let ((pool (gensym "POOL")))
    `(ak:with-accesskit-float-traps
       (let ((,pool (cffi:foreign-funcall "objc_autoreleasePoolPush" :pointer)))
         (unwind-protect (progn ,@body)
           (cffi:foreign-funcall "objc_autoreleasePoolPop" :pointer ,pool :void))))))

(defun window-class ()
  "A subclass of NSWindow, as SDL has one."
  (let ((class (objc-class "ClStackTestWindow")))
    (when (cffi:null-pointer-p class)
      (setf class (cffi:foreign-funcall "objc_allocateClassPair" :pointer (objc-class "NSWindow")
                                                                 :string "ClStackTestWindow" :size 0 :pointer))
      (cffi:foreign-funcall "objc_registerClassPair" :pointer class :void))
    class))

(defun make-window ()
  "A new window, 400 by 300 points, that is not on the screen: its pointer as an integer."
  (with-pool
    (send (objc-class "NSApplication") "sharedApplication" :pointer)
    ;; NSRect is four doubles in registers; without a frame; buffered; made at once.
    (let ((window (send (send (window-class) "alloc" :pointer) "initWithContentRect:styleMask:backing:defer:"
                        :double 100d0 :double 100d0 :double 400d0 :double 300d0 :uint64 0 :uint64 2 :int 0 :pointer)))
      (send window "setReleasedWhenClosed:" :int 0 :void)
      (cffi:pointer-address window))))

(defun window-alive-p (window)
  (with-pool
    (let ((windows (send (send (objc-class "NSApplication") "sharedApplication" :pointer) "windows" :pointer)))
      (/= 0 (logand 255 (send windows "containsObject:" :pointer (cffi:make-pointer window) :int))))))

(defun destroy-window (window)
  (when (window-alive-p window)
    (with-pool
      (send (cffi:make-pointer window) "close" :void)
      (send (cffi:make-pointer window) "release" :void))
    t))

(defun drain-messages ())

(defun call-with-window (function)
  (let ((window (make-window)))
    (unwind-protect (funcall function window)
      (destroy-window window))))

(defmacro with-window ((window) &body body)
  `(call-with-window (lambda (,window) ,@body)))

(defun content-view (window)
  (send (cffi:make-pointer window) "contentView" :pointer))

(defun wake (window &optional adapter)
  "Ask the view of WINDOW for its children, as AppKit does for a client: their number."
  (declare (ignore adapter))
  (with-pool
    (let ((children (send (content-view window) "accessibilityChildren" :pointer)))
      (if (cffi:null-pointer-p children) 0 (send children "count" :uint64)))))

(defun first-tree-error (window adapter)
  "The error of the tree function when the first client comes, or NIL."
  (wake window)
  (ak:accesskit-adapter-last-error adapter))
