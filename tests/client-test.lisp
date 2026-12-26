(in-package #:cl-stack-accesskit/tests)

;;; What a UI Automation client sees and does: tests/uia-client.ps1 in a second
;;; process, which looks at this process's window and at nothing else.

(teardown (stop-client))

(defun element (id)
  "Find the element with the author id ID and keep it in the client under that name."
  (ask "find" id id))

(defvar *requests* '() "(request . thread) of every action, newest first.")

(defun note-request (request)
  (push (cons request (bt:current-thread)) *requests*))

(defun requests ()
  "The requests since the last call, oldest first."
  (mapcar #'car (reverse (shiftf *requests* '()))))

(defmacro with-client-form ((adapter window &rest options) &body body)
  "BODY with the form in a hidden WINDOW and the client attached to it."
  `(with-form-adapter (,adapter ,window ,@(or options '(:tree #'form-tree :action #'note-request)))
     (setf *requests* '())
     (ok (eq t (attach ,window)) "the client finds the window")
     ,@body))

(defparameter *form-dump*
  '("Window" "Settings" "form"
    ("Button" "Save" "save") ("CheckBox" "Sound" "sound") ("Edit" "Name" "name")
    ("Slider" "Volume" "volume") ("Button" "Delete" "delete")))

(deftest a-client-reads-the-tree
  (with-client-form (adapter window)
    (ok (equal *form-dump* (ask "dump" "root")) "kinds, names and ids, in order")
    (ok (eq t (ak:accesskit-active-p adapter)))
    (mapc #'element '("save" "sound" "name" "volume" "delete"))
    (testing "patterns and their values"
      (ok (equal '("Invoke") (ask "patterns" "save")))
      (ok (equal '("Toggle") (ask "patterns" "sound")))
      (ok (equal "Off" (ask "pattern" "sound" "Toggle" "ToggleState")))
      (ok (equal "Ada" (ask "pattern" "name" "Value" "Value")))
      (ok (equal '(5d0 0d0 10d0 1d0)
                 (loop for property in '("Value" "Minimum" "Maximum" "SmallChange")
                       collect (ask "pattern" "volume" "RangeValue" property)))))
    (testing "state"
      (ok (eq t (ask "get" "save" "IsEnabled")))
      (ok (null (ask "get" "delete" "IsEnabled"))))
    (testing "bounds are in client pixels of the window; the client has them on the screen"
      (destructuring-bind (x y width height) (ask "get" "root" "BoundingRectangle")
        (declare (ignore height))
        (let ((scale (/ width 400)))
          (ok (equalp (list (+ x (* 10 scale)) (+ y (* 20 scale)) (* 100 scale) (* 30 scale))
                      (ask "get" "save" "BoundingRectangle"))))))
    (ok (null (element "no-such-id")))))

(deftest a-client-acts
  (with-client-form (adapter window)
    (mapc #'element '("save" "sound" "name" "volume"))
    (requests)
    (ok (eq t (ask "call" "save" "Invoke" "Invoke")))
    (ok (notany (lambda (entry) (eq (cdr entry) (bt:current-thread))) *requests*)
        "requests come on a thread of Windows, not on the window's")
    (ok (equal '(:action :click :node 2) (car (last (requests)))))
    (ok (eq t (ask "call" "sound" "Toggle" "Toggle")))
    (ok (equal '(:action :click :node 3) (car (last (requests)))))
    (ok (eq t (ask "call" "name" "Value" "SetValue" "Grüße")))
    (ok (equal '(:action :set-value :node 4 :value "Grüße") (car (last (requests)))))
    (ok (eq t (ask "call" "volume" "RangeValue" "SetValue" "#7")))
    (ok (equal '(:action :set-value :node 5 :numeric-value 7d0) (car (last (requests)))))
    (ok (quiet-counts-p) "every request was freed")))

;; SetFocus always brings the window to the front of the desktop, a hidden one too. So this
;; runs only when a person at the machine asked for it, and the client refuses the command
;; otherwise.
(deftest a-client-sets-the-focus
  (if (equal (uiop:getenv "CL_STACK_ACCESSKIT_FOCUS_TEST") "1")
      (with-client-form (adapter window)
        (element "name")
        (requests)
        (ok (eq t (ask "set-focus" "name")))
        (ok (equal '((:action :focus :node 4)) (requests))))
      (skip "it takes the focus of the desktop: set CL_STACK_ACCESSKIT_FOCUS_TEST to 1 to run it")))

(deftest updates-reach-the-client-with-their-events
  (with-client-form (adapter window)
    (mapc #'element '("sound" "name"))
    (ok (eq t (ask "watch")))
    (ok (eq t (ak:update-accesskit-adapter adapter (lambda () (list :nodes (form-nodes :name "Bob" :checked t))))))
    (ok (equal "Bob" (ask "pattern" "name" "Value" "Value")))
    (ok (equal "On" (ask "pattern" "sound" "Toggle" "ToggleState")))
    (let ((seen '()))
      (pump-until (lambda ()
                    (setf seen (append seen (ask "events")))
                    (and (find "sound" seen :key #'second :test #'equal) (find "name" seen :key #'second :test #'equal)))
                  :seconds 10)
      (ok (member '("ValuePatternIdentifiers.ValueProperty" "name" "Bob") seen :test #'equal))
      (ok (find-if (lambda (event) (and (equal "TogglePatternIdentifiers.ToggleStateProperty" (first event))
                                        (equal "sound" (second event))))
                   seen)))
    (ok (eq t (ask "unwatch")))))

(deftest the-focus-is-the-trees-while-the-window-has-it
  (with-client-form (adapter window)
    (mapc #'element '("save" "name"))
    (flet ((focus () (list (ask "get" "save" "HasKeyboardFocus") (ask "get" "name" "HasKeyboardFocus"))))
      (ok (equal '(nil nil) (focus)) "the window has no focus")
      ;; The message Windows would send; the desktop's focus stays where it is.
      (send-message window +wm-setfocus+)
      (ok (equal '(t nil) (focus)))
      (ak:update-accesskit-adapter adapter (lambda () (list :focus 4)))
      (ok (equal '(nil t) (focus)))
      (send-message window +wm-killfocus+)
      (ok (equal '(nil nil) (focus))))))

(deftest a-client-reads-and-selects-text
  (flet ((text-tree ()
           (tree (list (node 1 :window :children '(2))
                       (node 2 :text-input :author-id "text" :children '(3) :text-selection '(3 1 3 4) :bounds '(0 0 100 20)
                                           :actions '(:focus :set-text-selection))
                       (node 3 :text-run :value "äb cd" :character-lengths '(2 1 1 1 1) :word-starts '(0 3)
                                         :character-positions '(0 10 20 30 40) :character-widths '(10 10 10 10 10)
                                         :text-direction :left-to-right :bounds '(0 0 50 20)))
                 :focus 2)))
    (with-client-form (adapter window :tree #'text-tree :action #'note-request)
      (element "text")
      (ok (equal "äb cd" (ask "text" "text")))
      (ok (equal '("b c") (ask "selected-text" "text")))
      (ok (equal '("äb " "cd") (remove "" (ask "words" "text") :test #'equal)))
      (requests)
      (ok (equal "cd" (ask "select-text" "text" 3 5)))
      (ok (equal '(:action :set-text-selection :node 2 :set-text-selection (3 3 3 5)) (car (last (requests))))))))

(deftest a-client-that-comes-late-sees-the-tree-of-now
  (let ((name "Ada") (calls 0))
    (with-form-adapter (adapter window :tree (lambda () (incf calls) (form-tree :name name)) :action #'note-request)
      (loop for next in '("Bob" "Cy")
            do (setf name next)
               (ak:update-accesskit-adapter adapter (lambda () (error "nobody is there"))))
      (ok (zerop calls))
      (attach window)
      (element "name")
      (ok (equal "Cy" (ask "pattern" "name" "Value" "Value")))
      (ok (= 1 calls)))))

(deftest elements-that-are-gone-are-not-available
  (with-form-adapter (adapter window :tree (lambda () (tree (form-nodes :more (list (node 7 :button :label "More" :author-id "more")))))
                                     :action #'note-request)
    (attach window)
    (mapc #'element '("more" "save"))
    (ok (equal "More" (ask "get" "more" "Name")))
    (ak:update-accesskit-adapter adapter (lambda () (list :nodes (list (first (form-nodes))))))
    (ok (equal '(:error "ElementNotAvailableException") (ask "get" "more" "Name")) "a node that left the tree")
    (requests)
    (ok (eq :error (first (ask "call" "more" "Invoke" "Invoke"))) "cannot be used")
    (ok (null (requests)) "and the action function hears nothing of it")
    (ok (equal "Save" (ask "get" "save" "Name")))
    (ok (eq t (ak:free-accesskit-adapter adapter)))
    (ok (equal '(:error "ElementNotAvailableException") (ask "get" "save" "Name")) "the adapter was freed")
    (attach window)
    (ok (null (element "save")) "the window is there and has nothing in it")))

(deftest a-window-may-go-while-the-client-asks
  (let* ((window (make-window))
         (adapter (ak:make-accesskit-adapter window :tree #'form-tree :action #'note-request)))
    (unwind-protect
         (progn
           (attach window)
           (element "save")
           (send-command "storm" "save" 3000)
           (pump-until (constantly nil) :seconds 1/5)
           (destroy-window window)
           (ok (null (ak:update-accesskit-adapter adapter (constantly nil))))
           (let ((answered (take-answer)))
             (ok (integerp answered) "the client comes to its end"))
           (ok (eq t (ak:free-accesskit-adapter adapter))))
      (destroy-window window))))

(deftest a-broken-tree-function-shows-an-empty-window-until-an-update
  (let ((broken t))
    (with-form-adapter (adapter window :tree (lambda () (if broken (error "not yet") (form-tree))) :action #'note-request)
      (attach window)
      (ok (equal '("Window" "cl-stack-accesskit test window" "") (ask "dump" "root")))
      (setf broken nil)
      (ok (eq t (ak:update-accesskit-adapter adapter (constantly nil))))
      (ok (equal *form-dump* (ask "dump" "root"))))))

;;; --- threads ---

(deftest an-action-may-wait-for-the-windows-thread
  ;; The library holds no lock during the action function that an update needs.
  (let ((arrived nil) (done nil) (waited nil) (adapter-of-case nil))
    (with-client-form (adapter window :tree #'form-tree
                                      :action (lambda (request)
                                                (when (eq :click (getf request :action))
                                                  (setf arrived t)
                                                  (loop repeat 1000 until done do (sleep 1/100))
                                                  (setf waited done))))
      (setf adapter-of-case adapter)
      (element "save")
      (send-command "call" "save" "Invoke" "Invoke")
      (ok (pump-until (lambda () arrived)))
      (ok (eq t (ak:update-accesskit-adapter adapter-of-case (lambda () (list :focus 3)))))
      (setf done t)
      (ok (eq t (take-answer)))
      (ok waited "the update came to its end while the action function waited"))))

(deftest requests-arrive-while-other-threads-allocate-and-collect
  (let ((stop nil) (count 0) (collections 0))
    (with-client-form (adapter window :tree #'form-tree
                                      :action (lambda (request)
                                                (setf *sink* (make-list 1000 :initial-element request))
                                                (when (getf request :numeric-value) (incf count))))
      (element "volume")
      (let ((threads (list (bt:make-thread (lambda () (loop until stop do (setf *sink* (make-array 100000)))) :name "allocates")
                           (bt:make-thread (lambda ()
                                             (loop until stop do (collect-garbage) (incf collections) (sleep 1/100)))
                                           :name "collects"))))
        (unwind-protect
             (progn
               (ok (loop for value from 1 to 100
                         always (eq t (ask "call" "volume" "RangeValue" "SetValue" (format nil "#~D" (mod value 10))))))
               (ok (= 100 count) "every one came")
               (ok (< 5 collections)))
          (setf stop t)
          (mapc #'bt:join-thread threads)))
      (ok (null (ak:accesskit-adapter-last-error adapter)))
      (ok (quiet-counts-p)))))

(deftest an-error-in-the-action-function-is-kept
  (let ((seen '()))
    (with-client-form (adapter window :tree #'form-tree :action (lambda (request) (error "no ~(~A~)" (getf request :action)))
                                      :error-function (lambda (condition where)
                                                        (push (list (princ-to-string condition) where) seen)))
      (element "save")
      (ok (eq t (ask "call" "save" "Invoke" "Invoke")) "the client hears nothing of it")
      (ok (equal '("no click" :action) (first seen)))
      (ok (equal "no click" (princ-to-string (ak:accesskit-adapter-last-error adapter))))
      (ok (equal "Save" (ask "get" "save" "Name")) "and the window still answers")
      (ok (quiet-counts-p)))))

(deftest a-thousand-updates-with-a-client-that-reads
  (with-client-form (adapter window)
    (element "name")
    (send-command "storm" "name" 500)
    (loop for index from 1 to 1000
          do (ak:update-accesskit-adapter adapter (lambda () (list :nodes (form-nodes :name (princ-to-string index)))))
             (drain-messages))
    (ok (eql 500 (take-answer)) "every read was answered")
    (ok (equal "1000" (ask "pattern" "name" "Value" "Value")))
    (ok (quiet-counts-p))))
