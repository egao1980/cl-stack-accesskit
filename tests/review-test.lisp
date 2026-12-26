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

;;; --- every exit from the functions of the caller (H7) ---

(defun exhaust-the-stack (n)
  (+ n (exhaust-the-stack (1+ n))))

(defun abort-by-interrupt ()
  "What a developer does in a REPL: another thread interrupts this one with ABORT."
  (let ((thread (bt:current-thread)))
    (bt:make-thread (lambda () (bt:interrupt-thread thread #'abort)))
    (loop repeat 500 do (sleep 1/100))))

(defun left-by (leave &optional (error-function #'list))
  "Serve a window whose tree function is left by LEAVE when the first client comes: what
WAKE does then, what the last error is, where the error function heard of it, and, after
more messages, what an update answers once the tree function works."
  (let ((broken t) (heard '()))
    (with-window (window)
      (ak:with-accesskit-adapter (adapter window :tree (lambda () (if broken (funcall leave) (form-tree)))
                                                 :action #'list
                                                 :error-function (lambda (condition where)
                                                                   (push where heard)
                                                                   (funcall error-function condition where)))
        (let ((arrived (catch 'out
                         (with-simple-restart (abort "Leave the message.")
                           (handler-case (progn (wake window) :returned)
                             (serious-condition () :signalled)))))
              (last-error (ak:accesskit-adapter-last-error adapter)))
          (wake window)
          (send-message window +wm-setfocus+)
          (send-message window +wm-killfocus+)
          (setf broken nil)
          (list arrived
                (typecase last-error
                  (ak:accesskit-adapter-error (ak:accesskit-adapter-error-reason last-error))
                  (storage-condition :storage)
                  (error (princ-to-string last-error)))
                heard
                (ak:update-accesskit-adapter adapter (constantly nil))
                (quiet-counts-p)))))))

(defun left-in-a-thread (leave)
  "LEFT-BY on a thread that LEAVE may end."
  (bt:join-thread (bt:make-thread (lambda () (left-by leave)))))

(defun interrupted-while-it-waits ()
  "This thread waits for messages in a foreign function and is interrupted with ABORT; the
interrupt runs when a client's question calls into Lisp. What the wait does, the reason
of the last error, and what an update answers after more messages."
  (with-window (window)
    (ak:with-accesskit-adapter (adapter window :tree #'form-tree :action #'list)
      (let* ((thread (bt:current-thread))
             (other (bt:make-thread (lambda ()
                                      (sleep 1/2)
                                      (bt:interrupt-thread thread #'abort)
                                      (sleep 1/2)
                                      (wake window)
                                      ;; WM_NULL, so that the wait ends.
                                      (user32 "PostMessageW" :int :pointer (cffi:make-pointer window) :uint32 0
                                              :uint64 0 :int64 0))))
             (waited (with-simple-restart (abort "Leave the wait.")
                       (cffi:with-foreign-object (message :uint8 48)
                         (user32 "GetMessageW" :int :pointer message :pointer (cffi:null-pointer) :uint32 0 :uint32 0))
                       :returned)))
        (bt:join-thread other)
        (wake window)
        (send-message window +wm-setfocus+)
        (list waited
              (let ((last-error (ak:accesskit-adapter-last-error adapter)))
                (and last-error (ak:accesskit-adapter-error-reason last-error)))
              (ak:accesskit-active-p adapter)
              (ak:update-accesskit-adapter adapter (constantly nil)))))))

#+(and windows x86-64 sbcl)
(deftest-parametrize every-exit-from-the-tree-function-comes-back-to-accesskit
    ((form reason)
     :ids ("throw" "stack" "interrupt" "thread" "exit" "error-function")
     ('(left-by (lambda () (throw 'out :thrown))) :exit)
     ('(left-by (lambda () (exhaust-the-stack 0))) :storage)
     ('(left-by #'abort-by-interrupt) :exit)
     ('(left-in-a-thread #'sb-thread:abort-thread) :exit)
     ('(left-by #'sb-ext:exit) :exit)
     ('(left-by (lambda () (error "no tree")) (lambda (condition where) (throw 'out (list condition where)))) "no tree"))
  (let ((value (child-value form)))
    (ok (equal (list :returned reason '(:tree) t t) value) (princ-to-string value))))

#+(and windows x86-64 sbcl)
(deftest an-interrupt-that-meets-a-client-comes-back-to-accesskit
  (let ((value (child-value '(interrupted-while-it-waits))))
    (ok (equal '(:returned :exit t t) value) (princ-to-string value))))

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

;;; --- the message loop (M1) ---

(defun extreme-tree ()
  (tree (list (node 1 :window :children '(2) :transform '(3/2 0 0 3/2 0 0) :clips-children t)
              (node 2 :button :bounds (list 0 0 most-positive-double-float most-positive-double-float)))
        :focus 2))

#+(and windows x86-64 sbcl)
(deftest messages-inside-the-float-traps-macro-bear-any-number
  (ok (eq :lives (child-value '(with-form-adapter (adapter window :tree #'extreme-tree :action #'list)
                                (ak:with-accesskit-float-traps
                                  (wake window)
                                  (send-message window +wm-setfocus+)
                                  (send-message window +wm-killfocus+))
                                (and (null (ak:accesskit-adapter-last-error adapter)) :lives))))))

;;; --- text runs (H1, H2, H3, H4, M2, M3) ---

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
    (wake window)
    (flet ((updated (&rest nodes)
             (send-nodes adapter nodes)))
      (ok (eq :line-link (first (updated (text-run 6 "ef" :next-on-line 3)))) "a ring with a run that is not in the update")
      (ok (equal '(:line-link 3 6) (updated (node 6 :button))) "the other run becomes something else")
      (ok (equal '(:line-link 3 6) (updated (field 2 '(3 7)) (field 7 '(6))))
          "or gets a field of its own, below the old one")
      (ok (eq t (updated (text-run 6 "efg" :previous-on-line 3)))))))

(deftest a-text-run-keeps-its-field
  (with-form-adapter (adapter window :tree #'two-fields :action #'list)
    (wake window)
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
    (wake window)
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

;;; --- depth (M4) ---

(defun chain (from to &rest below)
  "Groups, each the only child of the one before, with the ids FROM to TO. BELOW are the children of the last."
  (loop for id from from to to
        collect (node id :group :children (if (= id to) below (list (1+ id))))))

(deftest a-tree-has-at-most-200-levels
  (with-form-adapter (adapter window :tree (lambda () (tree (chain 1 201))) :action #'list)
    (wake window)
    (ok (equal '(:depth 201) (refusal (lambda () (error (ak:accesskit-adapter-last-error adapter)))))))
  (with-form-adapter (adapter window :tree (lambda () (tree (append (chain 1 199 200 300) (list (node 200 :button)) (chain 300 300))))
                                     :action #'list)
    (wake window)
    (ok (null (ak:accesskit-adapter-last-error adapter)))
    (flet ((updated (&rest nodes)
             (send-nodes adapter nodes)))
      (ok (equal '(:depth 201) (updated (node 200 :group :children '(201)) (node 201 :button))) "a node too many")
      (ok (eq t (updated (node 1 :group :children '(2 400)) (node 400 :group :children '(401)) (node 401 :button))))
      (ok (equal '(:depth 401) (updated (node 1 :group :children '(2)) (node 199 :group :children '(200 300 400))))
          "a node that is not in the update moves down")
      (ok (eq t (updated (node 200 :button :label "last")))))))
