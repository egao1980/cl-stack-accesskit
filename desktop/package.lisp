(defpackage #:cl-stack-accesskit.desktop
  (:use #:cl)
  (:export #:private-desktop-error
           #:private-desktop-error-reason
           #:private-desktop-error-detail
           #:thread-desktop-name
           #:require-private-desktop
           #:run-on-private-desktop
           #:private-desktop-value)
  (:documentation "Processes on a Windows desktop of their own, so that nothing they do can take the
focus from the person at the machine. For tests that use a UI Automation client. Off
Windows the package has names and no functions."))
