(in-package #:cl-stack-accesskit)

;;; What the adapter needs of Linux, over accesskit_unix_adapter: AT-SPI on the session's
;;; accessibility bus. AccessKit calls all three callbacks on a thread of its own. See
;;; platform-windows.lisp.

(deftype window-handle ()
  "AccessKit asks for no window here. A number, such as that of an X11 window, only keeps a
second adapter for the same window away."
  '(or null (unsigned-byte 64)))

(defun current-thread ()
  (bt:current-thread))

(defun window-exists-p (window)
  (declare (ignore window))
  t)

(defun window-problem (window)
  (declare (ignore window))
  nil)

(defun make-native-adapter (window userdata)
  (declare (ignore window))
  (cl-stack-accesskit.ffi:accesskit-unix-adapter-new
   (cffi:callback tree-owed) userdata
   (cffi:callback action-wanted) userdata
   (cffi:callback client-gone) userdata))

(defun update-native-adapter (native)
  "Let the library ask UPDATE-WANTED for the update."
  (cl-stack-accesskit.ffi:accesskit-unix-adapter-update-if-active
   native (cffi:callback update-wanted) (cffi:null-pointer)))

(defun free-native-adapter (native)
  (cl-stack-accesskit.ffi:accesskit-unix-adapter-free native))

(defun tell-window-focus (native focused-p)
  (cl-stack-accesskit.ffi:accesskit-unix-adapter-update-window-focus-state native focused-p)
  t)

(defun tell-window-bounds (native outer inner)
  (with-foreign-values (outer-rect :double outer)
    (with-foreign-values (inner-rect :double inner)
      (cl-stack-accesskit.ffi:accesskit-unix-adapter-set-root-window-bounds native outer-rect inner-rect)))
  t)
