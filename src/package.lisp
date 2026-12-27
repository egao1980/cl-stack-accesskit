(defpackage #:cl-stack-accesskit
  (:use #:cl)
  (:documentation "AccessKit binding for cl-stack UI backends: library loading, conditions, accessibility trees from Lisp data, and the adapter that serves them to UI Automation for a window. The generated functions are in CL-STACK-ACCESSKIT.FFI. Apps do not call it.")
  (:export
   ;; the native library
   #:accesskit-platform
   #:accesskit-library-path
   #:load-accesskit-library
   #:check-accesskit-version
   #:call-with-accesskit-float-traps
   #:with-accesskit-float-traps
   ;; conditions and the one restart name CL does not have
   #:accesskit-error
   #:accesskit-library-not-found
   #:accesskit-library-not-found-platform
   #:accesskit-library-not-found-overlay
   #:accesskit-library-not-found-tried
   #:accesskit-library-already-loaded
   #:accesskit-library-already-loaded-loaded
   #:accesskit-library-already-loaded-requested
   #:accesskit-version-mismatch
   #:accesskit-version-mismatch-expected
   #:accesskit-version-mismatch-actual
   #:accesskit-invalid-node
   #:accesskit-invalid-node-id
   #:accesskit-invalid-node-property
   #:accesskit-invalid-tree
   #:accesskit-invalid-tree-reason
   #:accesskit-invalid-tree-ids
   #:accesskit-adapter-error
   #:accesskit-adapter-error-reason
   #:accesskit-adapter-error-adapter
   #:retry
   ;; the words of a tree
   #:accesskit-roles
   #:accesskit-actions
   #:accesskit-properties
   ;; trees and requests
   #:accesskit-tree-debug
   #:read-action-request
   ;; the adapter of a window
   #:accesskit-adapter
   #:make-accesskit-adapter
   #:update-accesskit-adapter
   #:free-accesskit-adapter
   #:with-accesskit-adapter
   #:accesskit-active-p
   #:accesskit-adapter-window
   #:accesskit-adapter-freed-p
   #:accesskit-adapter-last-error
   #:accesskit-live-counts
   #:update-accesskit-window-focus
   #:update-accesskit-window-bounds))
