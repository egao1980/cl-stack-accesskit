(in-package #:cl-stack-accesskit.desktop)

;;; The few functions of user32 and kernel32 this system calls, bound by hand, for
;;; 64-bit Windows. SwitchDesktop and SetThreadDesktop are left out on purpose: the
;;; first takes the person's whole screen.

(cffi:define-foreign-library user32 (:windows "user32.dll"))
(cffi:use-foreign-library user32)

(cffi:defcfun ("GetLastError" get-last-error) :uint32)
(cffi:defcfun ("GetCurrentThreadId" get-current-thread-id) :uint32)
(cffi:defcfun ("GetCurrentProcessId" get-current-process-id) :uint32)
(cffi:defcfun ("CloseHandle" close-handle) :boolean (handle :pointer))

(cffi:defcfun ("CreateDesktopW" create-desktop) :pointer
  (name :pointer) (device :pointer) (mode :pointer) (flags :uint32) (access :uint32) (security :pointer))
(cffi:defcfun ("CloseDesktop" close-desktop) :boolean (desktop :pointer))
(cffi:defcfun ("GetThreadDesktop" get-thread-desktop) :pointer (thread :uint32))
(cffi:defcfun ("GetUserObjectInformationW" get-user-object-information) :boolean
  (object :pointer) (index :int) (buffer :pointer) (size :uint32) (needed :pointer))

(cffi:defcfun ("GetForegroundWindow" get-foreground-window) :pointer)
(cffi:defcfun ("GetWindowThreadProcessId" get-window-thread-process-id) :uint32
  (window :pointer) (process-id :pointer))

(cffi:defcfun ("CreateJobObjectW" create-job-object) :pointer (security :pointer) (name :pointer))
(cffi:defcfun ("SetInformationJobObject" set-information-job-object) :boolean
  (job :pointer) (class :int) (information :pointer) (size :uint32))
(cffi:defcfun ("AssignProcessToJobObject" assign-process-to-job-object) :boolean
  (job :pointer) (process :pointer))
(cffi:defcfun ("IsProcessInJob" is-process-in-job) :boolean
  (process :pointer) (job :pointer) (result :pointer))
(cffi:defcfun ("TerminateJobObject" terminate-job-object) :boolean (job :pointer) (code :uint32))

(cffi:defcfun ("CreateProcessW" create-process) :boolean
  (application :pointer) (command-line :pointer) (process-security :pointer) (thread-security :pointer)
  (inherit :boolean) (flags :uint32) (environment :pointer) (directory :pointer)
  (startup :pointer) (information :pointer))
(cffi:defcfun ("OpenProcess" open-process) :pointer (access :uint32) (inherit :boolean) (id :uint32))
(cffi:defcfun ("TerminateProcess" terminate-process) :boolean (process :pointer) (code :uint32))
(cffi:defcfun ("ResumeThread" resume-thread) :uint32 (thread :pointer))
(cffi:defcfun ("WaitForSingleObject" wait-for-single-object) :uint32 (handle :pointer) (milliseconds :uint32))
(cffi:defcfun ("GetExitCodeProcess" get-exit-code-process) :boolean (process :pointer) (code :pointer))

(cffi:defcfun ("CreatePipe" create-pipe) :boolean
  (reader :pointer) (writer :pointer) (security :pointer) (size :uint32))
(cffi:defcfun ("SetHandleInformation" set-handle-information) :boolean
  (handle :pointer) (mask :uint32) (flags :uint32))
(cffi:defcfun ("PeekNamedPipe" peek-named-pipe) :boolean
  (pipe :pointer) (buffer :pointer) (size :uint32) (read :pointer) (available :pointer) (left :pointer))
(cffi:defcfun ("ReadFile" read-file) :boolean
  (file :pointer) (buffer :pointer) (size :uint32) (read :pointer) (overlapped :pointer))

(cffi:defcstruct startup-info
  (size :uint32) (reserved :pointer) (desktop :pointer) (title :pointer)
  (x :uint32) (y :uint32) (width :uint32) (height :uint32) (columns :uint32) (rows :uint32)
  (fill :uint32) (flags :uint32) (show :uint16) (reserved-size :uint16) (reserved-2 :pointer)
  (input :pointer) (output :pointer) (error :pointer))

(cffi:defcstruct process-information
  (process :pointer) (thread :pointer) (process-id :uint32) (thread-id :uint32))

(defconstant +generic-all+ #x10000000)
(defconstant +uoi-name+ 2)
(defconstant +extended-limit-information+ 9)
(defconstant +extended-limit-information-size+ 144)
(defconstant +limit-flags-offset+ 16)
(defconstant +kill-on-job-close+ #x2000)
(defconstant +query-limited-information+ #x1000)
(defconstant +handle-flag-inherit+ 1)
(defconstant +use-std-handles+ #x100)
(defconstant +create-suspended+ #x4)
(defconstant +create-no-window+ #x8000000)
