(in-package #:cl-stack-accesskit/tests)

;;; Cases of abort-test and review-test that use the client, in this process or in a child.

#+(and windows x86-64 sbcl)
(deftest a-process-may-end-with-an-adapter-and-a-client
  (multiple-value-bind (exit output)
      (run-child "(let ((window (make-window)))
  (ak:make-accesskit-adapter window :tree #'form-tree :action #'list)
  (attach window)
  (print (ask \"dump\" \"root\")))")
    (ok (eql 0 exit))
    (ok (search "Settings" output))
    (ok (search "DONE" output))))

(deftest a-throw-out-of-the-action-function-is-kept
  (let ((heard '()))
    (with-client-form (adapter window :tree #'form-tree
                                      :action (lambda (request) (declare (ignore request)) (throw 'nowhere nil))
                                      :error-function (lambda (condition where)
                                                        (push where heard)
                                                        (throw 'nowhere condition)))
      (element "save")
      (ok (eq t (ask "call" "save" "Invoke" "Invoke")))
      (ok (eq t (ask "call" "save" "Invoke" "Invoke")) "the next request arrives too")
      (ok (equal '(:action :action) heard))
      (ok (typep (ak:accesskit-adapter-last-error adapter) 'error))
      (ok (quiet-counts-p)))))

#+(and windows x86-64 sbcl)
(deftest a-client-reads-a-text-run-without-a-value
  (ok (equal '("" "")
             (child-value '(with-form-adapter (adapter window :tree (lambda ()
                                                                      (tree (list (node 1 :window :children '(2))
                                                                                  (field 2 '(3))
                                                                                  (node 3 :text-run))))
                                                             :action #'list)
                             (attach window)
                             (element "field-2")
                             (list (ask "text" "field-2") (ask "pattern" "field-2" "Value" "Value")))))))

(deftest the-roles-of-a-field-are-those-a-client-reads-text-from
  ;; The layer's own list has to agree with the library: only in a field an empty run
  ;; before another is refused.
  (let* ((roles (remove :text-run (ak:accesskit-roles)))
         (nodes (cons (node 1 :window :children (loop for nil in roles for id from 1000 collect id))
                      (loop for role in roles for id from 1000
                            collect (node id role :author-id (string role) :children (list (+ id 1000)))
                            collect (text-run (+ id 1000) "ab")))))
    (with-client-form (adapter window :tree (lambda () (tree nodes)) :action #'list)
      (let ((served (loop for role in roles
                          when (and (element (string role))
                                    (member "Text" (ask "patterns" (string role)) :test #'equal))
                            collect role))
            (known (loop for role in roles
                         when (reason-of (tree (list (node 1 :window :children '(2)) (node 2 role :children '(3 4))
                                                     (text-run 3 "") (text-run 4 "ab"))))
                           collect role)))
        (ok (< 10 (length served)))
        (ok (equal served known))))))
