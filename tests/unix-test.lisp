(in-package #:cl-stack-accesskit/tests)

;;; What a client in another process sees over AT-SPI, and clients that come and go while the
;;; program works.

(defun element (id &optional (elements (client "dump")))
  "The element with the author id ID of the answer to \"dump\", as a plist."
  (let ((found (find id elements :key #'fourth :test #'equal)))
    (when found
      (destructuring-bind (depth role name id states value box) found
        (list :depth depth :role role :name name :id id :states states :value value :box box)))))

(defun state-p (state element)
  (and (member state (getf element :states) :test #'string-equal) t))

(defun update (adapter &rest update)
  (ak:update-accesskit-adapter adapter (lambda () update)))

(deftest a-client-in-another-process-reads-the-tree
  (with-form-adapter (adapter window)
    (ok (= 1 (wake window adapter)))
    (let* ((elements (client "dump"))
           (save (element "save" elements))
           (volume (element "volume" elements)))
      (ok (equal '("form" "save" "sound" "name" "volume" "delete") (mapcar #'fourth elements))
          (princ-to-string elements))
      (ok (equal '(0 1 1 1 1 1) (mapcar #'first elements)) "five elements below the window")
      (ok (equal "Save" (getf save :name)))
      (ok (member (getf save :role) '("button" "push button") :test #'equal) (princ-to-string save))
      (ok (equal "check box" (getf (element "sound" elements) :role)))
      (ok (state-p "enabled" save))
      (ok (not (state-p "enabled" (element "delete" elements))) "a disabled button")
      (ok (equal "slider" (getf volume :role)))
      (ok (eql 5d0 (getf volume :value))))
    (ok (quiet-counts-p))))

(deftest a-client-sees-every-update
  (with-form-adapter (adapter window)
    (wake window adapter)
    (ok (not (state-p "checked" (element "sound"))))
    (ok (eq t (update adapter :nodes (form-nodes :name "Grace" :checked t :volume 7
                                                 :more (list (node 7 :button :label "More" :author-id "more"))))))
    (let ((elements (client "dump")))
      (ok (state-p "checked" (element "sound" elements)))
      (ok (eql 7d0 (getf (element "volume" elements) :value)))
      (ok (equal "More" (getf (element "more" elements) :name)) "a new element"))
    (update adapter :nodes (list (first (form-nodes))))
    (ok (null (element "more")) "and gone")))

(deftest the-window-tells-its-focus-and-its-place
  (with-form-adapter (adapter window)
    (wake window adapter)
    (ok (not (state-p "focused" (element "save"))) "no focus before the window has it")
    (ok (eq t (ak:update-accesskit-window-focus adapter t)))
    (ok (state-p "focused" (element "save")))
    (update adapter :focus 5)
    (let ((elements (client "dump")))
      (ok (state-p "focused" (element "volume" elements)))
      (ok (not (state-p "focused" (element "save" elements)))))
    (ak:update-accesskit-window-focus adapter nil)
    (ok (not (state-p "focused" (element "volume"))))
    (ok (eq t (ak:update-accesskit-window-bounds adapter '(100 200 520 530) '(110 220 510 520))))
    (ok (equal '(120 240 100 30) (getf (element "save") :box)) (princ-to-string (element "save")))))

(deftest a-focus-told-before-the-client-comes-is-kept
  (with-form-adapter (adapter window)
    (ok (eq t (ak:update-accesskit-window-focus adapter t)))
    (ok (eq t (ak:update-accesskit-window-bounds adapter '(100 200 520 530) '(110 220 510 520))))
    (wake window adapter)
    (let ((save (element "save")))
      (ok (state-p "focused" save))
      (ok (equal '(120 240 100 30) (getf save :box)) (princ-to-string save)))))

(deftest requests-come-on-another-thread
  (let ((requests '()))
    (with-form-adapter (adapter window :tree #'form-tree
                                       :action (lambda (request)
                                                 (push (list request (bt:current-thread)) requests)
                                                 (when (eq :focus (getf request :action))
                                                   (error "no focus today"))))
      (wake window adapter)
      (flet ((request-of (&rest command)
               (setf requests '())
               (apply #'client command)
               (wait-for (lambda () requests) :seconds 5)
               (first requests)))
        (destructuring-bind (&optional request thread) (request-of "act" "save" 0)
          (ok (equal '(:action :click :node 2) request) (princ-to-string request))
          (ok (not (eq thread (bt:current-thread)))))
        (let ((request (first (request-of "value" "volume" 8))))
          (ok (eq :set-value (getf request :action)) (princ-to-string request))
          (ok (eql 5 (getf request :node)))
          (ok (find 8 request :test #'equalp) "with the number"))
        (ok (equal '(:action :focus :node 3) (first (request-of "focus" "sound"))))
        (ok (wait-for (lambda () (ak:accesskit-adapter-last-error adapter)) :seconds 5))
        (ok (equal "no focus today" (princ-to-string (ak:accesskit-adapter-last-error adapter))) "its error is kept")
        (ok (element "save") "and the client is served on")))
    (ok (quiet-counts-p))))

(deftest the-wanted-function-says-that-a-client-waits
  (let ((wanted '()) (heard '()) (asked '()))
    (with-form-adapter (adapter window :tree (lambda () (push (bt:current-thread) asked) (form-tree))
                                       :action #'list
                                       :wanted (lambda ()
                                                 (push (bt:current-thread) wanted)
                                                 (error "no bell"))
                                       :error-function (lambda (condition where)
                                                         (push (list (princ-to-string condition) where) heard)))
      (ok (null wanted))
      (client-comes)
      (ok (wait-for (lambda () heard)))
      (ok (= 1 (length wanted)))
      (ok (not (eq (bt:current-thread) (first wanted))) "on a thread of AccessKit")
      (ok (equal '(("no bell" :wanted)) heard))
      (ok (null asked) "the tree function has not run")
      (ok (eq t (ak:accesskit-active-p adapter)))
      (ok (eq t (ak:update-accesskit-adapter adapter (lambda () (error "not called")))) "the whole tree goes first")
      (ok (equal (list (bt:current-thread)) asked) "on the thread of the adapter")
      (ok (element "save")))))

(defun blocked-signals (thread)
  "The signals that the thread of this process with the system's number THREAD does not get, as
a number with a bit for each."
  (with-open-file (status (format nil "/proc/self/task/~D/status" thread))
    (loop for line = (read-line status)
          when (eql 0 (search "SigBlk:" line))
            return (parse-integer line :start 7 :radix 16))))

(deftest a-signal-to-the-process-does-not-reach-accesskit-s-threads
  (let ((thread nil))
    (with-form-adapter (adapter window :tree #'form-tree :action #'list
                                       :wanted (lambda ()
                                                 (setf thread (cffi:foreign-funcall "gettid" :int))))
      (client-comes)
      (ok (wait-for (lambda () thread)))
      ;; The callback has returned when the client has its answer.
      (wake window adapter)
      (ok (element "save"))
      (flet ((blocked-p (signal) (logbitp (1- signal) (blocked-signals thread))))
        (ok (blocked-p 17) "SIGCHLD")
        (ok (blocked-p 2) "SIGINT")
        (ok (not (blocked-p 11)) "but a fault of its own does")))
    (ok (not (logbitp 16 (blocked-signals (cffi:foreign-funcall "gettid" :int))))
        "and the thread that made the adapter gets signals as before")))

(deftest an-error-of-the-tree-function-is-the-caller-s
  (let ((broken t) (asked 0))
    (with-form-adapter (adapter window :tree (lambda () (if broken (error "no tree today") (form-tree))) :action #'list)
      (ok (equal "no tree today" (princ-to-string (first-tree-error window adapter))))
      (ok (null (ak:accesskit-adapter-last-error adapter)))
      (setf broken nil)
      (ok (eq t (ak:update-accesskit-adapter adapter (lambda () (incf asked) nil))) "now the whole tree is sent")
      (ok (zerop asked) "in place of the update")
      (ok (element "save")))
    (ok (quiet-counts-p))))

(deftest a-client-goes-and-another-comes
  (let ((asked 0))
    (with-form-adapter (adapter window :tree (lambda () (incf asked) (form-tree)) :action #'list)
      (wake window adapter)
      (ok (= 1 asked))
      (client-goes)
      (ok (wait-for (lambda () (not (ak:accesskit-active-p adapter)))) "nobody is there")
      (ok (null (ak:update-accesskit-adapter adapter (lambda () (error "not called")))))
      (wake window adapter)
      (ok (= 2 asked) "the next one gets the whole tree")
      (ok (element "save")))))

(defun change-of-clients (adapter)
  "The client goes and another one comes, seen by ADAPTER."
  (client-goes)
  (wait-for (lambda () (not (ak:accesskit-active-p adapter))))
  (client-comes)
  (wait-for (lambda () (ak:accesskit-active-p adapter))))

(deftest an-update-made-for-a-client-that-has-gone-is-not-sent-to-the-next
  ;; AccessKit would end the process: the next one has no tree yet.
  (let ((asked 0))
    (with-form-adapter (adapter window :tree (lambda () (incf asked) (form-tree :name "Whole")) :action #'list)
      (wake window adapter)
      (ok (eq t (ak:update-accesskit-adapter adapter (lambda ()
                                                       (change-of-clients adapter)
                                                       (list :nodes (list (node 2 :button :label "Part" :author-id "save")))))))
      (ok (= 2 asked) "the whole tree went instead")
      (ok (equal "Save" (getf (element "save") :name)))
      (ok (eq t (update adapter :nodes (list (node 2 :button :label "Part" :author-id "save")))))
      (ok (equal "Part" (getf (element "save") :name)) "the table is that of the new tree")
      (ok (null (ak:update-accesskit-adapter adapter (lambda ()
                                                       (client-goes)
                                                       (wait-for (lambda () (not (ak:accesskit-active-p adapter))))
                                                       (list :focus 3))))
          "no client is left"))
    (ok (quiet-counts-p))))

(deftest clients-come-and-go-while-the-program-updates
  (with-form-adapter (adapter window)
    (flet ((send (index)
             (ak:update-accesskit-adapter
              adapter (lambda () (list :nodes (list (node 5 :slider :author-id "volume" :numeric-value (mod index 11))))))))
      (let* ((done nil)
             (other (bt:make-thread (lambda ()
                                      (unwind-protect (loop repeat 15 do (client "on") (client "off"))
                                        (setf done t)))
                                    :name "clients that come and go"))
             (sent (loop until done
                         for index from 0
                         count (send index))))
        (bt:join-thread other)
        (setf *client-there-p* nil) ; the thread's last word was "off"
        (ok (plusp sent) (format nil "~D updates were sent" sent))
        (wake window adapter)
        ;; AccessKit may still hear of the clients before: then the tree goes once more, and
        ;; the client may have an element that is gone.
        (ok (wait-for (lambda ()
                        (send 3)
                        (handler-case (element "volume")
                          (error () nil)))
                      :seconds 40)
            "the last client is served")))
    (ok (quiet-counts-p))))

(deftest an-adapter-is-freed-while-a-client-is-there
  (with-window (window)
    (client-comes)
    (loop repeat 20
          do (ak:with-accesskit-adapter (adapter window :tree #'form-tree :action #'list)
               (wait-for (lambda () (ak:accesskit-active-p adapter)) :seconds 5)
               (update adapter :focus 3)))
    (ok (quiet-counts-p))
    (ak:with-accesskit-adapter (adapter nil :tree #'form-tree :action #'list)
      (ak:with-accesskit-adapter (other nil :tree #'form-tree :action #'list)
        (ok (/= 0 (wake nil adapter)) "adapters without the number of a window")
        (ok (/= 0 (wake nil other)))
        (ok (= 2 (count "save" (client "dump") :key #'fourth :test #'equal)) "two windows of one program")))))

(deftest numbers-of-any-size-reach-a-client
  (with-form-adapter (adapter window :tree #'extreme-tree :action #'list)
    (ak:update-accesskit-window-bounds adapter '(0 0 4000 4000) '(0 0 4000 4000))
    (wake window adapter)
    (ok (= 2 (length (client "dump"))))
    (ok (null (ak:accesskit-adapter-last-error adapter)))))
