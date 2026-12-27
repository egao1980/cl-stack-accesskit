(in-package #:cl-stack-accesskit)

;;; What the adapter needs of Windows, over accesskit_windows_subclassing_adapter. The
;;; other platforms have the same functions: platform-macos.lisp, platform-unix.lisp, and
;;; platform-none.lisp where there is no library.

(cffi:define-foreign-library user32
  (:windows "user32.dll"))

(cffi:use-foreign-library user32)

(cffi:defcfun ("IsWindow" is-window) (:boolean :int) (window :pointer))

(cffi:defcfun ("IsWindowVisible" window-visible-p) (:boolean :int) (window :pointer))

(cffi:defcfun ("GetWindowThreadProcessId" window-thread) :uint32
  (window :pointer)
  (process :pointer))

(cffi:defcfun ("GetCurrentThreadId" current-thread) :uint32)

(cffi:defcfun ("GetCurrentProcessId" current-process) :uint32)

(deftype window-handle ()
  "An HWND."
  '(unsigned-byte 64))

(defun window-exists-p (window)
  (is-window (cffi:make-pointer window)))

(defun window-problem (window)
  "Why no adapter can be made for WINDOW here, a reason of ACCESSKIT-ADAPTER-ERROR, or NIL."
  (cffi:with-foreign-object (process :uint32)
    (let* ((pointer (cffi:make-pointer window))
           (thread (window-thread pointer process)))
      (cond ((zerop thread) :no-window)
            ((/= (current-process) (cffi:mem-ref process :uint32)) :other-process)
            ((/= (current-thread) thread) :wrong-thread)
            ((window-visible-p pointer) :window-visible)))))

(defun make-native-adapter (window userdata)
  (cl-stack-accesskit.ffi:accesskit-windows-subclassing-adapter-new
   (cffi:make-pointer window)
   (cffi:callback tree-wanted) userdata
   (cffi:callback action-wanted) userdata))

(defun update-native-adapter (native)
  "Let the library ask UPDATE-WANTED for the update, and raise the events of it."
  (let ((events (cl-stack-accesskit.ffi:accesskit-windows-subclassing-adapter-update-if-active
                 native (cffi:callback update-wanted) (cffi:null-pointer))))
    (unless (cffi:null-pointer-p events)
      (cl-stack-accesskit.ffi:accesskit-windows-queued-events-raise events))))

(defun free-native-adapter (native)
  (cl-stack-accesskit.ffi:accesskit-windows-subclassing-adapter-free native))

(defun tell-window-focus (native focused-p)
  "NIL: the adapter follows the window's own messages."
  (declare (ignore native focused-p))
  nil)

(defun tell-window-bounds (native outer inner)
  "NIL: Windows knows where the window is."
  (declare (ignore native outer inner))
  nil)
