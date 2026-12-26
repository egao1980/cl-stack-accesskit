(in-package #:cl-stack-accesskit)

;;; The adapter of a window, over accesskit_windows_subclassing_adapter.

(defclass accesskit-adapter () ()
  (:documentation "Serves the accessibility tree of one window. Made by MAKE-ACCESSKIT-ADAPTER and freed by FREE-ACCESSKIT-ADAPTER, both on the window's thread."))

(defun make-accesskit-adapter (window &key tree action error-function)
  "Serve the accessibility tree of WINDOW, a window handle (HWND) as an integer, of
this process and this thread, that was never visible. TREE is a function of no
arguments that returns the whole tree; it is called on this thread when the first
client comes. ACTION is a function of a request plist; it is called on threads of
Windows. ERROR-FUNCTION, when given, gets the condition and :TREE or :ACTION for an
error in one of them. Signals ACCESSKIT-ADAPTER-ERROR; its restart CONTINUE returns NIL."
  (declare (ignore window tree action error-function))
  (error "Not implemented: make-accesskit-adapter"))

(defun update-accesskit-adapter (adapter function)
  "When a client is there, call FUNCTION, which returns an update or NIL for no
change, and send the update. True when a client is there. FUNCTION is not called
otherwise, nor when the window is gone. When the client has no tree yet because the
tree function failed, the whole tree is sent and FUNCTION is not called.
The restart CONTINUE of its errors sends nothing and returns NIL."
  (declare (ignore adapter function))
  (error "Not implemented: update-accesskit-adapter"))

(defun free-accesskit-adapter (adapter)
  "Free ADAPTER: T. NIL when it is freed already. On the window's thread; before or
after the window is destroyed."
  (declare (ignore adapter))
  (error "Not implemented: free-accesskit-adapter"))

(defun accesskit-active-p (adapter)
  "True when a client asked for the tree of ADAPTER and ADAPTER is not freed."
  (declare (ignore adapter))
  (error "Not implemented: accesskit-active-p"))

(defun accesskit-adapter-window (adapter)
  "The window handle ADAPTER was made with."
  (declare (ignore adapter))
  (error "Not implemented: accesskit-adapter-window"))

(defun accesskit-adapter-freed-p (adapter)
  "True when ADAPTER was freed."
  (declare (ignore adapter))
  (error "Not implemented: accesskit-adapter-freed-p"))

(defun accesskit-adapter-last-error (adapter)
  "The last condition that an error in the tree or the action function of ADAPTER
signalled while a client was served, or NIL."
  (declare (ignore adapter))
  (error "Not implemented: accesskit-adapter-last-error"))

(defmacro with-accesskit-adapter ((variable window &rest options) &body body)
  "BODY with VARIABLE bound to a new adapter for WINDOW, made with OPTIONS as
MAKE-ACCESSKIT-ADAPTER takes them, and freed on every exit. Returns BODY's values."
  `(let ((,variable (make-accesskit-adapter ,window ,@options)))
     (unwind-protect (progn ,@body)
       (when ,variable (free-accesskit-adapter ,variable)))))
