(in-package #:cl-stack-accesskit/tests)

;;; Why the Lisp layer checks first: what AccessKit 0.24.0 does when it is given
;;; the same through the bindings. It ends the process, so every case is a Lisp of
;;; its own. A case that stops failing here means that a check may go.

(defvar *raw-tree* nil "A function that answers the native update for the raw adapter.")

(cffi:defcallback raw-tree :pointer ((userdata :pointer))
  (declare (ignore userdata))
  (if *raw-tree* (funcall *raw-tree*) (cffi:null-pointer)))

(defun raw-update (nodes &key (focus 1) (tree t))
  "A native update of NODES, each (id child...), with no check at all."
  (let ((update (ffi-call "accesskit_tree_update_with_focus" focus)))
    (when tree (ffi-call "accesskit_tree_update_set_tree_info" update (ffi-call "accesskit_tree_info_new" 1)))
    (loop for (id . children) in nodes
          for node = (ffi-call "accesskit_node_new" (position :group (ak:accesskit-roles)))
          do (dolist (child children) (ffi-call "accesskit_node_push_child" node child))
             (ffi-call "accesskit_tree_update_push_node" update id node))
    update))

(defun raw-adapter (window)
  (ffi-call "accesskit_windows_subclassing_adapter_new" (cffi:make-pointer window)
            (cffi:callback raw-tree) (cffi:null-pointer) (cffi:callback free-request) (cffi:null-pointer)))

(defun raw-case (function)
  "FUNCTION with a window that a raw adapter serves."
  (with-window (window)
    (raw-adapter window)
    (funcall function window)))

(defun raw-tree-case (nodes &rest options)
  "Activate a raw adapter with a tree of NODES."
  (setf *raw-tree* (lambda () (apply #'raw-update nodes options)))
  (raw-case #'wake))

(defparameter *aborts*
  '(("a child that is not there" "(raw-tree-case '((1 2)))" "neither in the current tree nor the ID of another node")
    ("a node that is nobody's child" "(raw-tree-case '((1) (2)))" "neither in the current tree nor a child of another")
    ("a child twice" "(raw-tree-case '((1 2 2) (2)))" "includes duplicate child")
    ("the focus on no node" "(raw-tree-case '((1)) :focus 9)" "is not in the node list")
    ("a first update without a tree" "(raw-tree-case '((1)) :tree nil)" "without a root tree")
    ("a window that is visible" "(let ((window (make-window :x -20000))) (show-window window) (raw-adapter window))"
     "must be created before the window is shown")
    ("a second adapter" "(raw-case #'raw-adapter)" "already instantiated")
    ("a window that is gone" "(let ((window (make-window))) (destroy-window window) (raw-adapter window))"
     "Invalid window handle")
    ("a question while the tree function runs"
     "(raw-case (lambda (window) (setf *raw-tree* (lambda () (wake window) (raw-update '((1))))) (wake window)))"
     "already borrowed"))
  "(what code message): CODE ends its process and MESSAGE is what Rust says.")

(defun run-children (codes)
  "RUN-CHILD on every one of CODES, a few at a time: ((exit output)...) in order."
  (let* ((results (make-array (length codes))) (lock (bt:make-lock "children"))
         (work (loop for code in codes for index from 0 collect (cons index code))))
    ;; Alone and first: it compiles what is not compiled for a plain Lisp yet.
    (run-child "" :seconds 300)
    (flet ((run ()
             (loop for job = (bt:with-lock-held (lock) (pop work))
                   while job
                   do (setf (aref results (car job))
                            (handler-case (multiple-value-list (run-child (cdr job)))
                              (error (condition) (list :error (princ-to-string condition))))))))
      (mapc #'bt:join-thread (loop repeat 4 collect (bt:make-thread #'run :name "runs children"))))
    (coerce results 'list)))

#+(and windows x86-64 sbcl)
(deftest accesskit-ends-the-process-for-what-the-lisp-layer-refuses
  (loop for (what nil message) in *aborts*
        for (exit output) in (run-children (mapcar #'second *aborts*))
        ;; #xC0000409: how a Rust panic with panic=abort ends on Windows.
        do (ok (and (eql #xC0000409 exit) (search "READY" output) (search message output) (not (search "DONE" output)))
               what)))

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
