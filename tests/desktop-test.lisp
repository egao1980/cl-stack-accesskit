(in-package #:cl-stack-accesskit/tests)

;;; Runs on a private desktop (cl-stack-accesskit/desktop), and the cases of
;;; cl-stack-accesskit/client-tests in such a run. No client is used from this process.

(defun desktop-reason (function)
  "The reason of the PRIVATE-DESKTOP-ERROR that FUNCTION signals, and its detail."
  (handler-case (progn (funcall function) nil)
    (desktop:private-desktop-error (condition)
      (values (desktop:private-desktop-error-reason condition)
              (desktop:private-desktop-error-detail condition)))))

(defun process-running-p (id)
  (let ((process (user32 "OpenProcess" :pointer :uint32 #x100000 :int 0 :uint32 id)))
    (unless (cffi:null-pointer-p process)
      (unwind-protect (/= 0 (user32 "WaitForSingleObject" :uint32 :pointer process :uint32 0))
        (user32 "CloseHandle" :int :pointer process)))))

(defun handle-count ()
  (cffi:with-foreign-object (count :uint32)
    (user32 "GetProcessHandleCount" :int :pointer (user32 "GetCurrentProcess" :pointer) :pointer count)
    (cffi:mem-ref count :uint32)))

(defun powershell (script)
  (list "pwsh" "-NoProfile" "-Command" script))

(defun number-in (file)
  "The number a child has written to FILE, or NIL as long as there is none."
  (handler-case (parse-integer (uiop:read-file-string file) :junk-allowed t)
    (file-error () nil)))

(deftest a-run-has-a-desktop-of-its-own
  (let ((mine (desktop:thread-desktop-name))
        (value (desktop:private-desktop-value "(list (desktop:thread-desktop-name) (desktop:require-private-desktop))"
                                              :systems '("cl-stack-accesskit/tests")
                                              :package '#:cl-stack-accesskit/tests :watch 0)))
    (ok (string= (first value) (second value)))
    (ng (string= mine (first value)))
    (ok (string= mine (desktop:thread-desktop-name)) "this thread stays where it was")))

(deftest output-arguments-and-exit-code-come-back
  (let* ((code nil)
         (output (with-output-to-string (out)
                   (setf code (desktop:run-on-private-desktop
                               (powershell "[Console]::OutputEncoding = [Text.Encoding]::UTF8; 'Grüße \"a b\"'; [Console]::Error.Write('no line end'); exit 7")
                               :output out :watch 0)))))
    (ok (eql 7 code))
    (ok (search (format nil "Grüße \"a b\"~%") output))
    (ok (search "no line end" output))))

(deftest a-desktop-that-is-not-private-is-refused
  (multiple-value-bind (reason name) (desktop-reason #'desktop:require-private-desktop)
    (ok (eq :not-private reason))
    (ok (string= name (desktop:thread-desktop-name))))
  (ok (eq :not-private (desktop-reason #'start-client)) "no client starts here"))

(deftest a-run-that-lasts-too-long-ends-with-all-it-started
  (uiop:with-temporary-file (:pathname file)
    (ok (eq :timeout
            (desktop-reason
             (lambda ()
               (desktop:run-on-private-desktop
                (powershell (format nil "$p = Start-Process pwsh '-NoProfile -Command Start-Sleep 100' -PassThru -NoNewWindow; Set-Content '~A' $p.Id; Start-Sleep 100"
                                    (uiop:native-namestring file)))
                :timeout 5 :watch 0)))))
    (let ((id (number-in file)))
      (ok (integerp id) "the child had started another process")
      (ok (and id (pump-until (lambda () (not (process-running-p id))))) "it has ended too"))))

(deftest a-window-of-the-run-in-front-ends-it
  ;; Nothing comes to the front here: the test itself says what is in front, a window of a
  ;; process that the run's first process started.
  (uiop:with-temporary-file (:pathname file)
    (let ((looks 0))
      (multiple-value-bind (reason detail)
          (desktop-reason
           (lambda ()
             (desktop:run-on-private-desktop
              (powershell (format nil "$p = Start-Process pwsh '-NoProfile -Command Start-Sleep 100' -PassThru -NoNewWindow; Set-Content '~A' $p.Id; Start-Sleep 100"
                                  (uiop:native-namestring file)))
              :timeout 60 :watch 0 :in-front (lambda ()
                                               (incf looks)
                                               (values 77 (or (number-in file) 0))))))
        (ok (eq :foreground reason))
        (ok (< 1 looks))
        (ok (equal detail (list 77 (number-in file))))
        (ok (pump-until (lambda () (not (process-running-p (number-in file))))) "the run has ended")))))

(deftest a-window-of-another-process-in-front-is-the-persons-affair
  (ok (eql 0 (desktop:run-on-private-desktop
              (powershell "exit 0")
              :watch 0 :in-front (lambda () (values 77 (user32 "GetCurrentProcessId" :uint32)))))))

(deftest nothing-is-left-open
  (flet ((run (command)
           (desktop-reason (lambda () (desktop:run-on-private-desktop command :watch 0)))))
    (run (powershell "exit 0"))
    (ok (eq :system-call (run '("no-such-program-anywhere"))))
    (let ((before (handle-count)))
      (loop repeat 5 do (run (powershell "exit 0")) (run '("no-such-program-anywhere")))
      (ok (<= (handle-count) (+ before 2))))))

;;; --- the cases with a client ---

(defun client-verdict (cases)
  "One assertion for each of CASES that did not pass, and one that says how many ran."
  (flet ((having (state) (remove state cases :key #'second :test-not #'eq)))
    (loop for (name state) in cases
          unless (member state '(:passed :skipped))
            do (fail (format nil "~A: ~(~A~)" name state)))
    (let ((count (format nil "~D cases with a client ran on a private desktop: ~D passed, ~D skipped; no window of theirs came to the front"
                         (length cases) (length (having :passed)) (length (having :skipped)))))
      (format t "~&~A~%" count)
      (ok (having :passed) count))))

(deftest the-cases-with-a-client-pass-on-a-private-desktop
  (client-verdict (desktop:private-desktop-value "(run-client-cases)"
                                                 :systems '("cl-stack-accesskit/client-tests")
                                                 :package '#:cl-stack-accesskit/tests)))
