(in-package #:cl-stack-accesskit/tests)

;;; Cases for the findings of the review of slice UI5. What ended the process
;;; before its repair runs in a Lisp of its own.

(defun refusal (function)
  "(reason id...) of the ACCESSKIT-INVALID-TREE that FUNCTION signals, or NIL."
  (handler-case (progn (funcall function) nil)
    (ak:accesskit-invalid-tree (condition)
      (cons (ak:accesskit-invalid-tree-reason condition) (ak:accesskit-invalid-tree-ids condition)))))

(defun send-nodes (adapter nodes)
  "What an update of NODES answers, or its refusal."
  (let* ((value nil)
         (refusal (refusal (lambda () (setf value (ak:update-accesskit-adapter adapter (lambda () (list :nodes nodes))))))))
    (or refusal value)))

(defun text-run (id text &rest properties)
  "A text run of ASCII characters."
  (apply #'node id :text-run :value text :character-lengths (loop repeat (length text) collect 1) properties))

(defun field (id children &rest properties)
  (apply #'node id :text-input :children children :author-id (format nil "field-~D" id) properties))

(defun two-fields (&key first second (runs (list (text-run 3 "ab") (text-run 6 "ef") (text-run 5 "cd"))) (first-runs '(3 6)))
  "A window with field 2, of FIRST-RUNS, and field 4, of run 5. FIRST and SECOND are more properties."
  (tree (list* (node 1 :window :children '(2 4)) (apply #'field 2 first-runs first) (apply #'field 4 '(5) second) runs)))

(defun child-value (form &key (seconds 60))
  "What FORM returns in a Lisp of its own, or its exit code and output when it does not return."
  (multiple-value-bind (exit output)
      (run-child (with-standard-io-syntax
                   (let ((*package* (find-package '#:cl-stack-accesskit/tests)))
                     (format nil "(format t \"~~&VALUE ~~S~~%\" ~S)" form)))
                 :seconds seconds)
    (let ((start (search "VALUE " output)))
      (if (and (eql 0 exit) (search "DONE" output) start)
          (let ((*package* (find-package '#:cl-stack-accesskit/tests)))
            (values (read-from-string output t nil :start (+ start (length "VALUE ")))))
          (list exit output)))))

(defun extreme-tree ()
  (tree (list (node 1 :window :children '(2) :transform '(3/2 0 0 3/2 0 0) :clips-children t)
              (node 2 :button :bounds (list 0 0 most-positive-double-float most-positive-double-float)))
        :focus 2))

;;; --- text runs (H1, H2, H3, H4, M2, M3) ---

(deftest a-selection-stays-in-its-own-field
  (flet ((selected (&rest selection)
           (refusal (lambda () (ak:accesskit-tree-debug (two-fields :first (list :text-selection selection)))))))
    (ok (null (selected 3 0 6 1)))
    (ok (equal '(:text-selection 2 5) (selected 5 0 5 1)) "a run of another field")
    (ok (equal '(:text-selection 2 5) (selected 3 0 5 1)) "one end is enough"))
  (ok (null (refusal (lambda ()
                       (ak:accesskit-tree-debug
                        (tree (list (node 1 :document :children '(2) :text-selection '(3 0 3 1))
                                    (node 2 :paragraph :children '(3)) (text-run 3 "ab")))))))
      "a run may be deeper than a child"))

(deftest the-links-of-a-line-stay-in-its-field-and-end
  (flet ((linked (a &optional b c)
           (refusal (lambda ()
                      (ak:accesskit-tree-debug
                       (two-fields :runs (list (apply #'text-run 3 "ab" a) (apply #'text-run 6 "ef" b) (apply #'text-run 5 "cd" c))))))))
    (ok (null (linked '(:next-on-line 6) '(:previous-on-line 3))))
    (dolist (link '(:next-on-line :previous-on-line))
      (testing (string link)
        (ok (equal '(:line-link 3 3) (linked (list link 3))) "a run that names itself")
        (ok (eq :line-link (first (linked (list link 6) (list link 3)))) "two that name each other")
        (ok (equal '(:line-link 3 5) (linked (list link 5))) "a run of another field")
        (ok (equal '(:line-link 3 2) (linked (list link 2))) "no text run"))))
  (with-form-adapter (adapter window :tree (lambda () (two-fields :runs (list (text-run 3 "ab" :next-on-line 6) (text-run 6 "ef") (text-run 5 "cd"))))
                                     :action #'list)
    (wake window adapter)
    (flet ((updated (&rest nodes)
             (send-nodes adapter nodes)))
      (ok (eq :line-link (first (updated (text-run 6 "ef" :next-on-line 3)))) "a ring with a run that is not in the update")
      (ok (equal '(:line-link 3 6) (updated (node 6 :button))) "the other run becomes something else")
      (ok (equal '(:line-link 3 6) (updated (field 2 '(3 7)) (field 7 '(6))))
          "or gets a field of its own, below the old one")
      (ok (eq t (updated (text-run 6 "efg" :previous-on-line 3)))))))

(deftest a-text-run-keeps-its-field
  (with-form-adapter (adapter window :tree #'two-fields :action #'list)
    (wake window adapter)
    (flet ((updated (&rest nodes)
             (send-nodes adapter nodes)))
      (ok (equal '(:moved-text-run 6) (updated (field 2 '(3)) (field 4 '(5 6)))) "a run goes to another field")
      (ok (equal '(:moved-text-run 6) (updated (node 1 :window :children '(2 4 6)) (field 2 '(3)))) "or to none")
      (ok (eq t (updated (field 2 '(3 7)) (node 7 :group :children '(6)))) "it may move below its field")
      (ok (equal '(:moved-text-run 6) (updated (field 2 '(3)) (field 4 '(5 7)))) "it goes with a node above it")
      (ok (eq t (updated (field 2 '(3)) (field 4 '(5 8)) (text-run 8 "ef"))) "a new id is a new run")
      (ok (eq t (updated (node 1 :window :children '(9)) (node 9 :group :children '(2 4)))) "a field may move with its runs"))))

(deftest an-empty-run-is-the-last-of-its-field
  (flet ((runs (&rest texts)
           (refusal (lambda ()
                      (ak:accesskit-tree-debug
                       (tree (list* (node 1 :window :children '(2))
                                    (field 2 (loop for nil in texts for id from 3 collect id))
                                    (loop for text in texts for id from 3 collect (text-run id text)))))))))
    (ok (null (runs "")))
    (ok (null (runs "ab" "")))
    (ok (equal '(:text-run 4) (runs "ab" "" "cd")))
    (ok (equal '(:text-run 3) (runs "" ""))))
  (with-form-adapter (adapter window :tree (lambda () (two-fields :runs (list (text-run 3 "ab") (text-run 6 "") (text-run 5 "")))) :action #'list)
    (wake window adapter)
    (flet ((updated (&rest nodes)
             (send-nodes adapter nodes)))
      (ok (equal '(:text-run 6) (updated (field 2 '(3 6 7)) (text-run 7 "x"))) "a run comes after it")
      (ok (equal '(:text-run 6) (updated (field 2 '(3 6 8)) (node 8 :group :children '(7)) (text-run 7 "x"))) "at any depth")
      (ok (equal '(:text-run 6) (updated (field 2 '(6 3)))) "another order")
      (ok (eq t (updated (field 2 '(3 7 6)) (text-run 7 "x"))))
      (ok (equal '(:text-run 7) (updated (text-run 7 ""))) "a run loses its text"))))

(deftest a-run-has-at-most-255-characters
  (flet ((long (length)
           (refusal (lambda ()
                      (ak:accesskit-tree-debug
                       (tree (list (field 1 '(2)) (text-run 2 (make-string length :initial-element #\a) :word-starts '(0 5)))))))))
    (ok (null (long 255)))
    (ok (equal '(:text-run 2) (long 256)))))

;;; --- depth (M4) ---

(defun chain (from to &rest below)
  "Groups, each the only child of the one before, with the ids FROM to TO. BELOW are the children of the last."
  (loop for id from from to to
        collect (node id :group :children (if (= id to) below (list (1+ id))))))

(deftest a-tree-has-at-most-200-levels
  (with-form-adapter (adapter window :tree (lambda () (tree (chain 1 201))) :action #'list)
    (ok (equal '(:depth 201) (refusal (lambda () (error (first-tree-error window adapter)))))))
  (with-form-adapter (adapter window :tree (lambda () (tree (append (chain 1 199 200 300) (list (node 200 :button)) (chain 300 300))))
                                     :action #'list)
    (wake window adapter)
    (ok (null (ak:accesskit-adapter-last-error adapter)))
    (flet ((updated (&rest nodes)
             (send-nodes adapter nodes)))
      (ok (equal '(:depth 201) (updated (node 200 :group :children '(201)) (node 201 :button))) "a node too many")
      (ok (eq t (updated (node 1 :group :children '(2 400)) (node 400 :group :children '(401)) (node 401 :button))))
      (ok (equal '(:depth 401) (updated (node 1 :group :children '(2)) (node 199 :group :children '(200 300 400))))
          "a node that is not in the update moves down")
      (ok (eq t (updated (node 200 :button :label "last")))))))
