(in-package #:cl-stack-accesskit/tests)

;;; Clients that come and go for minutes while the program updates, conses and starts
;;; processes: what could go wrong once in a hundred times. A system of its own.

(let ((*standard-output* *error-output*))
  (dolist (pc '(#xb8007db443 #xb8007db894 #xb8007daad0 #xb8007da8c4 #xb800b69acc))
    (format t "~&CRASH ~X ~A~%" pc (sb-di::code-header-from-pc (sb-sys:int-sap pc))))
  (sb-disassem:disassemble-memory (sb-sys:int-sap (- #xb8007db443 #xc0)) #x140)
  (terpri)
  (sb-disassem:disassemble-memory (sb-sys:int-sap (- #xb8007db894 #x60)) #xa0)
  (format t "~&CRASH end~%")
  (finish-output))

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
               (wake window adapter)))
           (format t "~&round done~%")
           (finish-output))
  (ok (quiet-counts-p)))
