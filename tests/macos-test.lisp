(in-package #:cl-stack-accesskit/tests)

;;; What the view of our own window answers to the questions of NSAccessibility.

(defun null-to-nil (pointer)
  (if (cffi:null-pointer-p pointer) nil pointer))

(defun answers-p (object message)
  (/= 0 (logand 255 (send object "respondsToSelector:" :pointer (selector message) :int))))

(defun text-of (object message)
  "The answer of OBJECT to MESSAGE as text, or NIL when it has none."
  (let ((answer (and (answers-p object message) (null-to-nil (send object message :pointer)))))
    (and answer (send (send answer "description" :pointer) "UTF8String" :string))))

(defun elements-below (object)
  "The accessibility elements below OBJECT, pointers that live as long as the pool."
  (let ((children (null-to-nil (send object "accessibilityChildren" :pointer))))
    (when children
      (loop for index below (send children "count" :uint64)
            for child = (send children "objectAtIndex:" :uint64 index :pointer)
            append (cons child (elements-below child))))))

(defun describe-element (object)
  (loop for (key message) in '((:role "accessibilityRole") (:title "accessibilityTitle") (:label "accessibilityLabel")
                               (:value "accessibilityValue") (:id "accessibilityIdentifier"))
        collect key collect (text-of object message)))

(defun element (window id)
  "The element of WINDOW with the author id ID."
  (find id (elements-below (content-view window))
        :key (lambda (object) (text-of object "accessibilityIdentifier")) :test #'equal))

(defun dump (window)
  (with-pool (mapcar #'describe-element (elements-below (content-view window)))))

(defun focused-id (window)
  "The author id of what WINDOW answers when it is asked for the focused element."
  (with-pool
    (let ((focused (null-to-nil (send (cffi:make-pointer window) "accessibilityFocusedUIElement" :pointer))))
      (and focused (text-of focused "accessibilityIdentifier")))))

(defun update (adapter &rest update)
  (ak:update-accesskit-adapter adapter (lambda () update)))

(deftest the-tests-run-on-the-main-thread
  (ok (main-thread-p) "AppKit and AccessKit take nothing else"))

(deftest a-window-that-is-none-is-refused
  (ok (eq :no-window (misuse (try-to-make 0))))
  (ok (eq :no-window (misuse (try-to-make 12345))) "the number is not followed")
  (with-window (window)
    (send (cffi:make-pointer window) "setContentView:" :pointer (cffi:null-pointer) :void)
    (ok (eq :no-window (misuse (try-to-make window))) "a window without a content view"))
  (let ((window (make-window)))
    (destroy-window window)
    (ok (eq :no-window (misuse (try-to-make window))) "a window that is gone")
    (ok (null (handler-bind ((ak:accesskit-adapter-error #'continue)) (try-to-make window))) "CONTINUE makes none")))

(deftest the-view-answers-with-the-tree
  (with-form-adapter (adapter window)
    (let ((elements (dump window)))
      (flet ((of (id key)
               (getf (find id elements :key (lambda (element) (getf element :id)) :test #'equal) key)))
        (dolist (id '("save" "sound" "name" "volume" "delete"))
          (ok (of id :role) (format nil "~A in ~S" id elements)))
        (ok (equal "AXButton" (of "save" :role)))
        (ok (member "Save" (list (of "save" :title) (of "save" :label)) :test #'equal))
        (ok (equal "AXCheckBox" (of "sound" :role)))
        (ok (equal "Ada" (of "name" :value)))
        (ok (equal "5" (of "volume" :value)))))
    (ok (quiet-counts-p))))

(deftest the-view-answers-with-every-update
  (with-form-adapter (adapter window)
    (wake window)
    (ok (eq t (update adapter :nodes (form-nodes :name "Grace" :volume 7
                                                 :more (list (node 7 :button :label "More" :author-id "more"))))))
    (with-pool
      (ok (equal "Grace" (text-of (element window "name") "accessibilityValue")))
      (ok (equal "7" (text-of (element window "volume") "accessibilityValue")))
      (ok (element window "more") "a new element"))
    (update adapter :nodes (list (first (form-nodes))))
    (with-pool (ok (null (element window "more")) "and gone"))))

(deftest a-request-comes-inside-the-question
  (let ((adapter nil) (requests '()) (inside '()))
    (with-window (window)
      (setf adapter (ak:make-accesskit-adapter
                     window :tree #'form-tree
                            :action (lambda (request)
                                      (push (list request (bt:current-thread)) requests)
                                      (setf inside (list (misuse (update adapter :focus 3))
                                                         (misuse (ak:update-accesskit-window-focus adapter t))
                                                         (misuse (ak:free-accesskit-adapter adapter))))
                                      (error "no click today"))))
      (unwind-protect
           (with-pool
             (send (element window "save") "accessibilityPerformPress" :int)
             (destructuring-bind (&optional request thread) (first requests)
               (ok (eq :click (getf request :action)) (princ-to-string request))
               (ok (eql 2 (getf request :target)))
               (ok (eq thread (bt:current-thread)) "on the thread of the window"))
             (ok (equal '(:busy :busy :busy) inside) "where the adapter cannot be used")
             (ok (equal "no click today" (princ-to-string (ak:accesskit-adapter-last-error adapter))) "its error is kept")
             (ok (eq t (update adapter :focus 3)) "afterwards it can"))
        (ak:free-accesskit-adapter adapter)))
    (ok (quiet-counts-p))))

(deftest the-window-answers-with-the-focused-element
  (with-form-adapter (adapter window)
    (wake window)
    (ok (eq t (ak:update-accesskit-window-focus adapter t)))
    (ok (equal "save" (focused-id window)) "the forwarder on the class of the window")
    (update adapter :focus 5)
    (ok (equal "volume" (focused-id window)))
    (with-window (other)
      (ok (null (focused-id other)) "a window of the class without an adapter")
      (ak:with-accesskit-adapter (second other :tree #'form-tree :action #'list)
        (wake other)
        (ak:update-accesskit-window-focus second t)
        (ok (equal "save" (focused-id other)) "a second adapter of the class")))
    (ok (equal "volume" (focused-id window)))))

(deftest an-adapter-that-is-gone-leaves-the-view-as-it-was
  (with-window (window)
    (ak:with-accesskit-adapter (adapter window :tree #'form-tree :action #'list)
      (ok (/= 0 (wake window))))
    (ok (= 0 (wake window)))
    (ok (null (focused-id window)))
    (ok (quiet-counts-p))))

(deftest numbers-of-any-size-reach-the-view
  (with-form-adapter (adapter window :tree #'extreme-tree :action #'list)
    (ok (/= 0 (wake window)))
    (ok (plusp (length (dump window))))
    (ok (null (ak:accesskit-adapter-last-error adapter)))))
