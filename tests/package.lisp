(defpackage #:cl-stack-accesskit/tests
  (:use #:cl #:rove)
  (:local-nicknames (#:ak #:cl-stack-accesskit)
                    (#:ffi #:cl-stack-accesskit.ffi)
                    (#:gen #:cl-stack-accesskit.generator)
                    (#:bt #:bordeaux-threads)))
