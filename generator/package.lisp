(defpackage #:cl-stack-accesskit.generator
  (:use #:cl)
  (:documentation "Writes src/bindings.lisp from the vendored AccessKit header. A development tool: cl-stack-accesskit does not load it.")
  (:export #:include-directory
           #:bindings-file
           #:bound-headers
           #:generate-bindings
           #:write-bindings-file
           #:shim-file
           #:generate-shim))
