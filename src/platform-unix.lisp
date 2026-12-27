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

(defconstant +sigset-size+ 128
  "The octets of a sigset_t in the C libraries of Linux.")

;;; A new thread has the signal mask of the one that starts it. AccessKit's threads must
;;; get no signal that is sent to the process, such as SIGCHLD: SBCL's handler passes one that
;;; comes to a foreign thread on to a Lisp thread and leaves every signal it handles blocked
;;; in the foreign one, SIGSEGV among them. SBCL needs that one to read special variables on
;;; x86-64, so the next callback on the thread would end the process.
(defmacro with-signals-kept-here (&body body)
  "BODY, whose new threads get only the signals of their own faults and the one with which
SBCL stops a thread for its garbage collector."
  `(cffi:with-foreign-objects ((blocked :uint8 +sigset-size+) (before :uint8 +sigset-size+))
     (cffi:foreign-funcall "sigfillset" :pointer blocked :int)
     ;; SIGILL SIGTRAP SIGABRT SIGBUS SIGFPE SIGSEGV SIGUSR2 SIGSYS
     (dolist (signal '(4 5 6 7 8 11 12 31))
       (cffi:foreign-funcall "sigdelset" :pointer blocked :int signal :int))
     (cffi:foreign-funcall "pthread_sigmask" :int 0 :pointer blocked :pointer before :int) ; SIG_BLOCK
     (unwind-protect (progn ,@body)
       (cffi:foreign-funcall "pthread_sigmask" :int 2 :pointer before :pointer (cffi:null-pointer) :int))))

(defun make-native-adapter (window userdata)
  (declare (ignore window))
  (with-signals-kept-here
      (cl-stack-accesskit.ffi:accesskit-unix-adapter-new
       (cffi:callback tree-owed) userdata
       (cffi:callback action-wanted) userdata
       (cffi:callback client-gone) userdata)))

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
