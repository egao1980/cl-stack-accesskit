(defpackage #:cl-stack-accesskit/unsupported-tests
  (:use #:cl #:rove)
  (:local-nicknames (#:ak #:cl-stack-accesskit)))

(in-package #:cl-stack-accesskit/unsupported-tests)

;;; A platform without a library, such as linux-arm64: the package is loaded and says so.

(defun make-one ()
  (ak:make-accesskit-adapter 1 :tree #'list :action #'list))

(deftest the-package-loads-without-a-library
  (ok (null (ak:accesskit-library-path)))
  (ok (stringp (ak:accesskit-platform)))
  (ok (ak:accesskit-roles) "the words are there"))

(deftest no-adapter-can-be-made-and-the-condition-says-why
  (let ((condition (handler-case (make-one)
                     (error (condition) condition))))
    (ok (typep condition 'ak:accesskit-adapter-error))
    (ok (eq :unsupported-platform (ak:accesskit-adapter-error-reason condition)))
    (ok (search "UNSUPPORTED-PLATFORM" (princ-to-string condition))))
  (ok (null (handler-bind ((ak:accesskit-adapter-error #'continue)) (make-one))) "CONTINUE goes on without one")
  (ok (eql 0 (getf (ak:accesskit-live-counts) :adapters))))

(deftest a-library-that-is-asked-for-is-missing
  (let ((condition (handler-case (ak:load-accesskit-library)
                     (error (condition) condition))))
    (ok (typep condition 'ak:accesskit-library-not-found))
    (ok (equal (ak:accesskit-platform) (ak:accesskit-library-not-found-platform condition)))))
