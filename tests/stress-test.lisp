(in-package #:cl-stack-accesskit/tests)

;;; Clients that come and go for minutes while the program updates, conses and starts
;;; processes: what could go wrong once in a hundred times. A system of its own.

(deftest clients-come-and-go-for-minutes
  (loop repeat 40
        do (with-form-adapter (adapter window)
             (let* ((done nil)
                    (other (bt:make-thread (lambda ()
                                             (unwind-protect (loop repeat 15 do (client "on") (client "off"))
                                               (setf done t))))))
               (loop until done
                     for index from 0
                     do (ak:update-accesskit-adapter
                         adapter (lambda () (list :nodes (list (node 5 :slider :numeric-value (mod index 11)))))))
               (bt:join-thread other)
               (setf *client-there-p* nil)
               (wake window adapter)))
           (format t "~&round done~%")
           (finish-output))
  (ok (quiet-counts-p)))
