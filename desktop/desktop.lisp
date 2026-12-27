(in-package #:cl-stack-accesskit.desktop)

(define-condition private-desktop-error (error)
  ((reason :initarg :reason :reader private-desktop-error-reason
           :documentation ":FOREGROUND, :NOT-PRIVATE, :TIMEOUT, :NO-VALUE or :SYSTEM-CALL.")
   (detail :initarg :detail :reader private-desktop-error-detail))
  (:documentation "A run on a private desktop was ended or could not be made. The detail is, for
:FOREGROUND, (WINDOW PROCESS-ID) of the run's window that came to the front of the caller's
desktop; for :NOT-PRIVATE, the name of the desktop the thread is on; for :TIMEOUT, the seconds;
for :NO-VALUE, the exit code; for :SYSTEM-CALL, (FUNCTION CODE) of Windows.")
  (:report (lambda (condition stream)
             (let ((detail (private-desktop-error-detail condition)))
               (ecase (private-desktop-error-reason condition)
                 (:foreground
                  (format stream "Window ~D of process ~D, started on a private desktop, came to the front of ~
                                  this one. The run was ended." (first detail) (second detail)))
                 (:not-private
                  (format stream "This runs on a private desktop only, and the thread is on ~S. ~
                                  A UI Automation client can take the focus from the person at the machine." detail))
                 (:timeout (format stream "The run on a private desktop was ended after ~D seconds." detail))
                 (:no-value (format stream "The Lisp on a private desktop gave no value. Its exit code is ~D." detail))
                 (:system-call (format stream "~A failed with the error ~D of Windows."
                                       (first detail) (second detail))))))))

(defun desktop-error (reason detail)
  (error 'private-desktop-error :reason reason :detail detail))

(defun checked (function value)
  "VALUE, what FUNCTION of Windows answered, unless that says it failed."
  (when (or (null value) (and (cffi:pointerp value) (cffi:null-pointer-p value)))
    (desktop-error :system-call (list function (get-last-error))))
  value)

(defmacro with-handle ((variable form &optional (close 'close-handle)) &body body)
  "BODY with the handle FORM makes, closed on every way out."
  `(let ((,variable ,form))
     (unwind-protect (progn ,@body) (,close ,variable))))

;;; --- which desktop ---

(defparameter *prefix* "cl-stack-accesskit-"
  "How the name of every desktop made here begins. tests/uia-client.ps1 looks for it too.")

(defun thread-desktop-name ()
  "The name of the desktop of the calling thread. The person's is called \"Default\"."
  (let ((size 512))
    (cffi:with-foreign-object (buffer :uint8 size)
      (checked "GetUserObjectInformationW"
               (get-user-object-information (get-thread-desktop (get-current-thread-id)) +uoi-name+
                                            buffer size (cffi:null-pointer)))
      (values (cffi:foreign-string-to-lisp buffer :encoding :utf-16le)))))

(defun require-private-desktop ()
  "The name of the calling thread's desktop when this system made it; otherwise a
PRIVATE-DESKTOP-ERROR, :NOT-PRIVATE. Whatever starts a UI Automation client calls it first."
  (let ((name (thread-desktop-name)))
    (if (eql (mismatch *prefix* name) (length *prefix*))
        name
        (desktop-error :not-private name))))

;;; --- the parts of a run ---

(defun make-job ()
  "A job object: the processes in it and all they start end when its handle is closed."
  (let ((job (checked "CreateJobObjectW" (create-job-object (cffi:null-pointer) (cffi:null-pointer))))
        (done nil))
    (unwind-protect
         (cffi:with-foreign-object (limits :uint8 +extended-limit-information-size+)
           (dotimes (i +extended-limit-information-size+) (setf (cffi:mem-aref limits :uint8 i) 0))
           (setf (cffi:mem-ref limits :uint32 +limit-flags-offset+) +kill-on-job-close+)
           (checked "SetInformationJobObject"
                    (set-information-job-object job +extended-limit-information+
                                                limits +extended-limit-information-size+))
           (setf done t)
           job)
      (unless done (close-handle job)))))

(defun make-desktop (name)
  (cffi:with-foreign-string (name name :encoding :utf-16le)
    (checked "CreateDesktopW" (create-desktop name (cffi:null-pointer) (cffi:null-pointer)
                                              0 +generic-all+ (cffi:null-pointer)))))

(defun call-with-pipe (function)
  "FUNCTION on the two ends of a pipe: ours, and one a child process inherits."
  (cffi:with-foreign-objects ((reader :pointer) (writer :pointer))
    (checked "CreatePipe" (create-pipe reader writer (cffi:null-pointer) 0))
    (with-handle (reader (cffi:mem-ref reader :pointer))
      (with-handle (writer (cffi:mem-ref writer :pointer))
        (checked "SetHandleInformation"
                 (set-handle-information writer +handle-flag-inherit+ +handle-flag-inherit+))
        (funcall function reader writer)))))

(defun start-process (command desktop writer job)
  "Start COMMAND, a list of strings, on the desktop called DESKTOP, in JOB from its first
instruction on, with no console window and its output to WRITER. The handle of the process."
  (cffi:with-foreign-objects ((startup '(:struct startup-info)) (information '(:struct process-information)))
    (dotimes (i (cffi:foreign-type-size '(:struct startup-info))) (setf (cffi:mem-aref startup :uint8 i) 0))
    (cffi:with-foreign-strings ((desktop desktop :encoding :utf-16le)
                                (line (uiop:escape-windows-command command) :encoding :utf-16le))
      (cffi:with-foreign-slots ((size (desktop-name desktop) flags output error) startup (:struct startup-info))
        (setf size (cffi:foreign-type-size '(:struct startup-info))
              desktop-name desktop
              flags +use-std-handles+
              output writer
              error writer))
      (checked "CreateProcessW"
               (create-process (cffi:null-pointer) line (cffi:null-pointer) (cffi:null-pointer) t
                               (logior +create-suspended+ +create-no-window+)
                               (cffi:null-pointer) (cffi:null-pointer) startup information)))
    (cffi:with-foreign-slots ((process thread) information (:struct process-information))
      (let ((done nil))
        (with-handle (thread thread)
          (unwind-protect
               (progn
                 (checked "AssignProcessToJobObject" (assign-process-to-job-object job process))
                 (resume-thread thread)
                 (setf done t)
                 process)
            (unless done
              (terminate-process process 1)
              (close-handle process))))))))

(defun make-relay (reader stream)
  "A function that writes to STREAM the whole lines that wait in the pipe READER, text in
UTF-8, and with a true argument the rest too."
  (let ((line (make-array 256 :element-type '(unsigned-byte 8) :adjustable t :fill-pointer 0)))
    (flet ((put ()
             (let ((count (length line)))
               (cffi:with-foreign-object (octets :uint8 (1+ count))
                 (dotimes (i count) (setf (cffi:mem-aref octets :uint8 i) (aref line i)))
                 (write-string (remove #\Return (cffi:foreign-string-to-lisp octets :count count :encoding :utf-8))
                               stream)))
             (setf (fill-pointer line) 0)))
      (lambda (rest-p)
        (cffi:with-foreign-objects ((buffer :uint8 4096) (count :uint32))
          (loop while (and (peek-named-pipe reader (cffi:null-pointer) 0 (cffi:null-pointer) count (cffi:null-pointer))
                           (plusp (cffi:mem-ref count :uint32))
                           (read-file reader buffer 4096 count (cffi:null-pointer)))
                do (dotimes (i (cffi:mem-ref count :uint32))
                     (let ((octet (cffi:mem-aref buffer :uint8 i)))
                       (vector-push-extend octet line)
                       (when (= octet 10) (put))))))
        (when (and rest-p (plusp (length line))) (put))
        (finish-output stream)))))

;;; --- the watcher ---

(defun process-in-job-p (id job)
  (let ((process (open-process +query-limited-information+ nil id)))
    ;; one we may not open is another person's or the system's: ours can always be opened
    (unless (cffi:null-pointer-p process)
      (with-handle (process process)
        (cffi:with-foreign-object (result :int)
          (and (is-process-in-job process job result)
               (/= 0 (cffi:mem-ref result :int))))))))

(defun window-in-front ()
  "The handle of the window in front of this thread's desktop and its process id, or 0 and 0."
  (let ((window (get-foreground-window)))
    (cffi:with-foreign-object (id :uint32)
      (setf (cffi:mem-ref id :uint32) 0)
      (get-window-thread-process-id window id)
      (values (cffi:pointer-address window) (cffi:mem-ref id :uint32)))))

(defun check-foreground (job in-front)
  "End JOB and signal when the window in front belongs to one of its processes. The person
may change windows as they like: only the owner of the handle counts, and nothing of the
window is read."
  (multiple-value-bind (window id) (funcall in-front)
    (when (and (/= id 0) (process-in-job-p id job))
      (terminate-job-object job 1)
      (desktop-error :foreground (list window id)))))

(defun seconds ()
  (/ (get-internal-real-time) internal-time-units-per-second))

(defun run-in-job (command job output timeout check)
  (let ((name (format nil "~A~D-~36R" *prefix* (get-current-process-id)
                      (random (expt 36 8) (make-random-state t)))))
    (with-handle (desktop (make-desktop name) close-desktop)
      (call-with-pipe
       (lambda (reader writer)
         (with-handle (process (start-process command name writer job))
           (let ((relay (make-relay reader output))
                 (end (+ (seconds) timeout)))
             (loop
               (funcall check)
               (funcall relay nil)
               (when (= 0 (wait-for-single-object process 5))
                 (return))
               (when (> (seconds) end)
                 (terminate-job-object job 1)
                 (funcall relay t)
                 (desktop-error :timeout timeout)))
             (terminate-job-object job 1)
             (funcall relay t)
             (cffi:with-foreign-object (code :uint32)
               (checked "GetExitCodeProcess" (get-exit-code-process process code))
               (cffi:mem-ref code :uint32)))))))))

;;; --- runs ---

(defun run-on-private-desktop (command &key (output *standard-output*) (timeout 600) (watch 5)
                                         (in-front #'window-in-front))
  "Run COMMAND, a list of a program and its arguments, on a new private desktop, write what
it prints to OUTPUT, wait for its end, and answer its exit code. It inherits the environment.

The front of the caller's own desktop is watched all the while, some milliseconds between two
looks, and for WATCH seconds after. When a window of the run comes there, or TIMEOUT seconds
are over, the run is ended and a PRIVATE-DESKTOP-ERROR signalled, :FOREGROUND or :TIMEOUT.

The run is COMMAND's process and every process started below it. All of them have ended when
this returns or is left in any other way. The desktop is never shown.

IN-FRONT answers the handle and the process id of the window in front; a test of the watcher
gives its own."
  (with-handle (job (make-job))
    (flet ((check () (check-foreground job in-front)))
      (prog1 (run-in-job command job output timeout #'check)
        (loop with end = (+ (seconds) watch)
              while (< (seconds) end)
              do (check)
                 (sleep 1/200))))))

(defun image-registry ()
  "A source registry with exactly the systems of this image, for a child."
  `(:source-registry
    ,@(loop for directory in (remove-duplicates
                              (loop for name in (asdf:already-loaded-systems)
                                    for system = (asdf:registered-system name)
                                    for directory = (and system (asdf:system-source-directory system))
                                    when directory collect (uiop:native-namestring directory))
                              :test #'string-equal)
            collect `(:directory ,directory))
    :ignore-inherited-configuration))

(defun write-child-code (stream form systems package value-file)
  "What the Lisp of PRIVATE-DESKTOP-VALUE loads."
  (with-standard-io-syntax
    (format stream "(require :asdf)
(asdf:initialize-source-registry '~S)
(handler-case
    (let ((*standard-output* (make-broadcast-stream)) (*error-output* (make-broadcast-stream)))
      (handler-bind ((warning #'muffle-warning)) (mapc #'asdf:load-system '~S)))
  (error (condition) (format t \"~~&~~A~~%\" condition) (finish-output) (uiop:quit 3)))
(cl-stack-accesskit.desktop:require-private-desktop)
;; no error box: nobody could close it
(cffi:foreign-funcall \"SetErrorMode\" :uint32 3 :uint32)
(let ((value (let ((*package* (find-package ~S))) (eval (read-from-string ~S)))))
  (with-open-file (out ~S :direction :output :if-exists :supersede :external-format :utf-8)
    (with-standard-io-syntax (prin1 value out))))
(finish-output)
(uiop:quit 0)~%"
            (image-registry) (cons "cl-stack-accesskit/desktop" systems)
            (string package) form (uiop:native-namestring value-file))))

(defun private-desktop-value (form &rest options &key systems (package '#:cl-user) output timeout watch)
  "The value of FORM, a string, in a new Lisp like this one on a private desktop. It finds the
systems this image has loaded where this image found them, loads SYSTEMS, and reads FORM in
PACKAGE. The value has to be readable. OUTPUT, TIMEOUT and WATCH are RUN-ON-PRIVATE-DESKTOP's,
and so are the errors; :NO-VALUE is signalled when the Lisp ends without a value. SBCL only."
  (declare (ignore output timeout watch))
  (uiop:with-temporary-file (:pathname value-file)
    (uiop:with-temporary-file (:stream out :pathname code-file :type "lisp" :external-format :utf-8)
      (write-child-code out form systems package value-file)
      :close-stream
      (let ((code (apply #'run-on-private-desktop
                         (list (uiop:native-namestring sb-ext:*runtime-pathname*)
                               "--core" (uiop:native-namestring sb-ext:*core-pathname*)
                               "--dynamic-space-size" (format nil "~DMB" (floor (sb-ext:dynamic-space-size) (* 1024 1024)))
                               "--noinform" "--no-sysinit" "--no-userinit" "--disable-debugger"
                               "--load" (uiop:native-namestring code-file))
                         (loop for (key value) on options by #'cddr
                               unless (member key '(:systems :package)) append (list key value)))))
        (with-open-file (in value-file :external-format :utf-8)
          (let ((value (with-standard-io-syntax
                         (let ((*read-eval* nil)) (read in nil in)))))
            (if (and (eql code 0) (not (eq value in)))
                value
                (desktop-error :no-value code))))))))
