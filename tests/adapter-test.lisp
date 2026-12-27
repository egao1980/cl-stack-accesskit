(in-package #:cl-stack-accesskit/tests)

;;; The adapter of a window without a client: WAKE does what Windows does when
;;; one comes. Every case has a window of its own, never shown.

(defun adapter-count ()
  (getf (ak:accesskit-live-counts) :adapters))

(defmacro with-form-adapter ((adapter window &rest options) &body body)
  "BODY with a hidden WINDOW and an ADAPTER that serves the form."
  `(with-window (,window)
     (ak:with-accesskit-adapter (,adapter ,window ,@(or options '(:tree #'form-tree :action #'list)))
       ,@body)))

(defun misuse-of (function)
  "The reason of the ACCESSKIT-ADAPTER-ERROR that FUNCTION signals, or what came instead."
  (let ((condition (condition-of function)))
    (if (typep condition 'ak:accesskit-adapter-error)
        (ak:accesskit-adapter-error-reason condition)
        condition)))

(defmacro misuse (&body body)
  `(misuse-of (lambda () ,@body)))

(defun elsewhere (function)
  "What FUNCTION answers on another thread."
  (bt:join-thread (bt:make-thread function :name "another thread")))

(deftest an-adapter-is-made-and-freed
  (with-window (window)
    (let* ((before (adapter-count))
           #+windows (procedure (window-procedure window))
           (adapter (ak:make-accesskit-adapter window :tree #'form-tree :action #'list)))
      (ok (typep adapter 'ak:accesskit-adapter))
      (ok (eql window (ak:accesskit-adapter-window adapter)))
      (ok (null (ak:accesskit-active-p adapter)) "nobody has asked yet")
      (ok (null (ak:accesskit-adapter-last-error adapter)))
      (ok (= (1+ before) (adapter-count)))
      #+windows (ok (/= procedure (window-procedure window)) "it stands before the window's procedure")
      (ok (eq t (ak:free-accesskit-adapter adapter)))
      (ok (ak:accesskit-adapter-freed-p adapter))
      #+windows (ok (= procedure (window-procedure window)) "which is back after the end")
      (ok (= before (adapter-count)))
      (ok (null (ak:free-accesskit-adapter adapter)) "twice is nothing")
      (ok (null (ak:accesskit-active-p adapter)))
      (ak:with-accesskit-adapter (again window :tree #'form-tree :action #'list)
        (ok (not (zerop (wake window again))) "the window can have another one afterwards")
        (ok (ak:accesskit-active-p again))))))

(deftest the-macro-frees-on-every-exit
  (with-window (window)
    (let ((before (adapter-count)) (kept nil))
      (ok (equal '(1 2) (multiple-value-list
                         (ak:with-accesskit-adapter (adapter window :tree #'form-tree :action #'list)
                           (setf kept adapter)
                           (values 1 2)))))
      (ok (ak:accesskit-adapter-freed-p kept))
      (ok (condition-from (ak:with-accesskit-adapter (adapter window :tree #'form-tree :action #'list)
                            (setf kept adapter)
                            (error "out"))))
      (ok (ak:accesskit-adapter-freed-p kept))
      (ok (= before (adapter-count))))))

(deftest what-a-window-must-be-told-is-refused-or-done
  (with-form-adapter (adapter window)
    (ok (eq #+windows nil #-windows t (ak:update-accesskit-window-focus adapter t)) "NIL where the system does it")
    (ok (eq #+windows nil #-windows t (ak:update-accesskit-window-focus adapter nil)))
    (ok (eq #+linux t #-linux nil (ak:update-accesskit-window-bounds adapter '(0 0 420 330) '(10 20 410 320))))
    (ok (equal '(:outer 5) (handler-case (ak:update-accesskit-window-bounds adapter 5 '(0 0 1 1))
                             (ak:accesskit-invalid-node (condition)
                               (list (ak:accesskit-invalid-node-property condition) (type-error-datum condition))))))
    (ok (typep (condition-from (ak:update-accesskit-window-bounds adapter '(0 0 1 1) '(0 0 1))) 'type-error))
    (ok (eq :wrong-thread (elsewhere (lambda () (misuse (ak:update-accesskit-window-focus adapter t))))))
    (ok (eq :wrong-thread (elsewhere (lambda () (misuse (ak:update-accesskit-window-bounds adapter '(0 0 1 1) '(0 0 1 1)))))))
    (ok (null (ak:accesskit-active-p adapter)) "none of it needs a client")
    (ak:free-accesskit-adapter adapter)
    (ok (eq :freed (misuse (ak:update-accesskit-window-focus adapter t))))
    (ok (null (handler-bind ((ak:accesskit-adapter-error #'continue))
                (ak:update-accesskit-window-focus adapter t))))))

(defun try-to-make (window)
  (ak:make-accesskit-adapter window :tree #'form-tree :action #'list))

#+windows
(deftest what-accesskit-would-end-the-process-for-is-an-error
  (let ((before (adapter-count)) (gone (make-window)) (shown (make-window :x -20000)))
    (destroy-window gone)
    (ok (eq :no-window (misuse (try-to-make gone))) "a window that is gone")
    (ok (eq :other-process (misuse (try-to-make (cffi:pointer-address (user32 "GetDesktopWindow" :pointer)))))
        "a window of another process")
    (unwind-protect (progn (show-window shown)
                      (ok (eq :window-visible (misuse (try-to-make shown))) "a window that is visible already"))
      (destroy-window shown))
    (ok (null (handler-bind ((ak:accesskit-adapter-error #'continue)) (try-to-make gone))) "CONTINUE makes none")
    (ok (= before (adapter-count)))))

(deftest a-window-has-one-adapter-made-with-both-functions
  (let ((before (adapter-count)))
    (with-window (window)
      #-linux (ok (eq :wrong-thread (elsewhere (lambda () (misuse (try-to-make window))))) "a window of another thread")
      (ak:with-accesskit-adapter (adapter window :tree #'form-tree :action #'list)
        (ok (eq :window-has-adapter (misuse (try-to-make window))) "a second adapter")
        (ok (null (handler-bind ((ak:accesskit-adapter-error #'continue)) (try-to-make window))) "CONTINUE makes none")
        (ok (not (ak:accesskit-adapter-freed-p adapter)) "the first one stays"))
      (ok (typep (condition-from (ak:make-accesskit-adapter window :tree 5 :action #'list)) 'type-error))
      (ok (typep (condition-from (ak:make-accesskit-adapter window :tree #'form-tree)) 'error) "both functions are needed")
      (ok (typep (condition-from (ak:make-accesskit-adapter window :tree #'form-tree :action #'list :wanted 5)) 'type-error))
      (ok (typep (condition-from (try-to-make -1)) 'type-error))
      #-linux (ok (typep (condition-from (try-to-make nil)) 'type-error)))
    (ok (= before (adapter-count)))))

(deftest the-tree-function-is-asked-when-the-first-client-comes
  (let ((calls '()))
    (with-form-adapter (adapter window :tree (lambda () (push (bt:current-thread) calls) (form-tree)) :action #'list)
      (drain-messages)
      (ok (null calls) "not before")
      (ok (not (zerop (wake window adapter))) "the window answers")
      (ok (equal (list (bt:current-thread)) calls) "once, on the window's thread")
      (ok (eq t (ak:accesskit-active-p adapter)))
      (wake window adapter)
      (ok (= 1 (length calls)) "the second question is answered from what the library holds"))))

(deftest without-a-client-an-update-does-nothing
  (let ((calls 0))
    (with-form-adapter (adapter window)
      (ok (null (ak:update-accesskit-adapter adapter (lambda () (incf calls) nil))))
      (let ((start (seconds)))
        (loop repeat 100000 do (ak:update-accesskit-adapter adapter (lambda () (incf calls) nil)))
        (ok (< (- (seconds) start) 2) "100,000 of them take less than two seconds"))
      (ok (zerop calls) "the function is not called"))))

(deftest an-active-adapter-takes-updates
  (with-form-adapter (adapter window)
    (wake window adapter)
    (flet ((update (&rest update) (ak:update-accesskit-adapter adapter (lambda () update))))
      (ok (eq t (update)) "NIL from the function: nothing changed")
      (ok (eq t (update :nodes (list (node 2 :button :label "Store")))) "a node")
      (ok (eq t (update :focus 3)) "the focus alone")
      (ok (eq t (update :nodes (list (node 5 :slider :children '(50)) (node 50 :label :value "max")))) "a new child")
      (ok (eq t (update :nodes (list (node 5 :slider)))) "and gone")
      (ok (eq :missing-child (handler-case (update :nodes (list (node 5 :slider :children '(50))))
                               (ak:accesskit-invalid-tree (condition) (ak:accesskit-invalid-tree-reason condition))))
          "a node that is gone has to be sent again")
      (ok (eq t (update :nodes (list (node 5 :slider :children '(50)) (node 50 :label)))))
      (ok (eq t (update :nodes (list (node 5 :slider) (node 4 :text-input :children '(50))))) "a node moves, both parents sent")
      (ok (eq t (update :nodes (list (node 1 :window :children '(2 3 5 6 50))))) "its parent goes, it stays")
      (ok (eq t (update :nodes (list (node 50 :label :labelled-by '(2)))))))
    (ok (quiet-counts-p))))

(deftest a-refused-update-sends-nothing-and-changes-nothing
  (with-form-adapter (adapter window)
    (wake window adapter)
    (labels ((update (&rest update) (ak:update-accesskit-adapter adapter (lambda () update)))
             (refused (&rest update)
               (let ((condition (condition-of (lambda () (apply #'update update)))))
                 (if (typep condition 'ak:accesskit-invalid-tree)
                     (cons (ak:accesskit-invalid-tree-reason condition) (ak:accesskit-invalid-tree-ids condition))
                     condition))))
      (update :nodes (list (node 3 :check-box :children '(30)) (node 30 :label) (node 6 :button :labelled-by '(30))) :focus 30)
      (ok (equal '(:missing-child 9) (refused :nodes (list (node 2 :button :children '(9))))))
      (ok (equal '(:orphan-node 9) (refused :nodes (list (node 9 :button)))))
      (ok (equal '(:duplicate-node 2) (refused :nodes (list (node 2 :button) (node 2 :link)))))
      (ok (equal '(:duplicate-child 30) (refused :nodes (list (node 2 :button :children '(30)))))
          "a node moves and its old parent was not sent")
      (ok (eq :cycle (first (refused :nodes (list (node 30 :group :children '(1)))))) "the root below itself")
      (ok (eq :cycle (first (refused :nodes (list (node 1 :window :children '(2 4 5 6)) (node 30 :group :children '(3))))))
          "a ring that leaves the tree")
      (ok (equal '(:missing-focus 9) (refused :focus 9)))
      (ok (equal '(:missing-focus 30) (refused :nodes (list (node 3 :check-box) (node 6 :button))))
          "the node with the focus goes and the focus was not moved")
      (ok (equal '(:missing-reference 6 30) (refused :nodes (list (node 3 :check-box)) :focus 1))
          "a node goes that another one, not in the update, names")
      (ok (typep (condition-of (lambda () (update :root 2))) 'ak:accesskit-invalid-node) "a tree keeps its root")
      (ok (typep (condition-of (lambda () (update :nodes (list (node 2 :buton))))) 'ak:accesskit-invalid-node))
      (ok (equal "mine" (handler-case (ak:update-accesskit-adapter adapter (lambda () (error "mine")))
                          (error (condition) (princ-to-string condition))))
          "an error of the function goes to the caller")
      (ok (null (ak:accesskit-adapter-last-error adapter)) "and is not kept: the caller had it")
      (ok (null (handler-bind ((ak:accesskit-error #'continue)) (update :focus 9))) "CONTINUE sends nothing")
      (ok (eq t (update :nodes (list (node 30 :label :value "still there")))) "the tree is what it was"))
    (ok (quiet-counts-p))))

;; On Linux the tree function runs inside UPDATE-ACCESSKIT-ADAPTER, whose caller gets the
;; error: see unix-test.lisp.
#-linux
(deftest an-error-in-the-tree-function-is-kept
  (let ((broken t) (seen '()) (asked 0))
    (with-form-adapter (adapter window :tree (lambda () (if broken (error "no tree today") (form-tree)))
                                       :action #'list
                                       :error-function (lambda (condition where)
                                                         (push (list (princ-to-string condition) where) seen)
                                                         (error "and again")))
      (wake window adapter)
      (ok (equal "no tree today" (princ-to-string (ak:accesskit-adapter-last-error adapter))))
      (ok (equal '(("no tree today" :tree)) seen) "the error function gets it; an error of its own is dropped")
      (ok (ak:accesskit-active-p adapter) "a client is there")
      (ok (equal "no tree today" (handler-case (ak:update-accesskit-adapter adapter (lambda () (incf asked) nil))
                                   (error (condition) (princ-to-string condition))))
          "an update asks the tree function again, and its error is the caller's")
      (setf broken nil)
      (ok (eq t (ak:update-accesskit-adapter adapter (lambda () (incf asked) nil))) "now the whole tree is sent")
      (ok (zerop asked) "in place of the update")
      (ok (eq t (ak:update-accesskit-adapter adapter (lambda () (incf asked) (list :focus 3)))))
      (ok (= 1 asked)))
    (with-form-adapter (adapter window :tree (lambda () (tree '())) :action #'list)
      (wake window adapter)
      (ok (typep (ak:accesskit-adapter-last-error adapter) 'ak:accesskit-invalid-tree) "a tree that is none is an error too"))
    (ok (quiet-counts-p))))

(deftest an-adapter-is-not-used-inside-its-own-functions
  (let ((adapter nil) (inside '()))
    (flet ((try () (setf inside (list (misuse (ak:update-accesskit-adapter adapter #'list))
                                      (misuse (ak:free-accesskit-adapter adapter))))))
      (with-window (window)
        (setf adapter (ak:make-accesskit-adapter window :tree (lambda () (try) (form-tree)) :action #'list))
        (unwind-protect
             (progn
               (wake window adapter)
               (ok (equal '(:busy :busy) inside) "in the tree function")
               (setf inside '())
               (ok (eq t (ak:update-accesskit-adapter adapter (lambda () (try) nil))))
               (ok (equal '(:busy :busy) inside) "in the function of an update")
               (ok (null (ak:accesskit-adapter-last-error adapter)))
               (ok (eq t (ak:update-accesskit-adapter adapter (constantly nil))) "afterwards it works"))
          (ak:free-accesskit-adapter adapter))))))

(deftest an-adapter-belongs-to-its-thread-and-its-window
  (let ((window (make-window)))
    (unwind-protect
         (let ((adapter (try-to-make window)))
           (wake window adapter)
           (ok (eq :wrong-thread (elsewhere (lambda () (misuse (ak:update-accesskit-adapter adapter (constantly nil)))))))
           (ok (eq :wrong-thread (elsewhere (lambda () (misuse (ak:free-accesskit-adapter adapter))))))
           (ok (eq adapter (ak:accesskit-adapter-error-adapter
                            (elsewhere (lambda () (condition-from (ak:free-accesskit-adapter adapter)))))))
           (ok (eq t (elsewhere (lambda () (ak:accesskit-active-p adapter)))) "asking is free")
           (destroy-window window)
           ;; AccessKit has no window on Linux.
           #-linux (ok (null (ak:update-accesskit-adapter adapter (lambda () (error "called"))))
                       "the window is gone: nothing to do, and the function is not called")
           (ok (eq t (ak:free-accesskit-adapter adapter)) "it is still freed")
           (ok (eq :freed (misuse (ak:update-accesskit-adapter adapter (constantly nil)))))
           (ok (null (handler-bind ((ak:accesskit-adapter-error #'continue))
                       (ak:update-accesskit-adapter adapter (constantly nil))))))
      (destroy-window window))))

(deftest a-thousand-updates-leave-nothing-behind
  (with-form-adapter (adapter window)
    (wake window adapter)
    (ok (loop for index from 1 to 1000
              always (eq t (ak:update-accesskit-adapter
                            adapter
                            (lambda ()
                              (list :nodes (list (node 5 :slider :label "Volume" :numeric-value (mod index 11)
                                                                 :children (list (+ 100 index)))
                                                 (node (+ 100 index) :label :value (princ-to-string index)))
                                    :focus (if (oddp index) 2 (+ 100 index))))))))
    (ok (quiet-counts-p))))

;;; --- the other adapter, bound and not used by the Lisp layer ---

(cffi:defcallback no-tree :pointer ((userdata :pointer))
  (declare (ignore userdata))
  (cffi:null-pointer))

(cffi:defcallback free-request :void ((request :pointer) (userdata :pointer))
  (declare (ignore userdata))
  (ffi-call "accesskit_action_request_free" request))

#+(and windows x86-64)
(deftest the-plain-adapter-answers-a-message-through-its-binding
  (with-window (window)
    (let* ((null (cffi:null-pointer))
           (adapter (ffi-call "accesskit_windows_adapter_new" (cffi:make-pointer window) nil
                              (cffi:callback free-request) null)))
      (unwind-protect
           (cffi:with-foreign-object (result :uint8 16)
             (flet ((ask-for (object)
                      (ffi-call "accesskit_windows_adapter_handle_wm_getobject" result adapter 0 object
                                (cffi:callback no-tree) null)
                      (list (cffi:mem-ref result :uint8) (cffi:mem-ref result :int64 8))))
               (ok (equal '(1 0) (ask-for 1)) "an object that AccessKit does not serve")
               (destructuring-bind (has value) (ask-for -25)
                 (ok (and (eql 1 has) (not (eql 0 value))) "the UI Automation root: an LRESULT"))))
        (ffi-call "accesskit_windows_adapter_free" adapter)))))
