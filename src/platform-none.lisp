(in-package #:cl-stack-accesskit)

;;; A platform for which AccessKit's release has no library, linux-arm64 among them: the
;;; package loads, and no adapter can be made. See platform-windows.lisp.

(deftype window-handle () t)

(defun current-thread ()
  (bt:current-thread))

(defun window-exists-p (window)
  (declare (ignore window))
  nil)

(defun window-problem (window)
  (declare (ignore window))
  :unsupported-platform)

(defun unsupported ()
  (error 'accesskit-adapter-error :reason :unsupported-platform))

(defun make-native-adapter (window userdata)
  (declare (ignore window userdata))
  (unsupported))

(defun update-native-adapter (native)
  (declare (ignore native))
  (unsupported))

(defun free-native-adapter (native)
  (declare (ignore native))
  (unsupported))

(defun tell-window-focus (native focused-p)
  (declare (ignore native focused-p))
  (unsupported))

(defun tell-window-bounds (native outer inner)
  (declare (ignore native outer inner))
  (unsupported))
