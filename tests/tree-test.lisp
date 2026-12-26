(in-package #:cl-stack-accesskit/tests)

;;; Trees as Lisp data: the words, every property on its way into a native node,
;;; and requests on their way back. No window and no client here.

(defun single (&rest properties)
  "The debug text of a tree with one window that has PROPERTIES."
  (ak:accesskit-tree-debug (tree (list (apply #'node 1 :window properties)))))

(deftest words-are-the-words-of-the-header
  (ok (equal (mapcar (lambda (member) (member-keyword member "ACCESSKIT_ROLE_")) (enum-members "accesskit_role"))
             (ak:accesskit-roles))
      "182 roles in header order")
  (ok (equal (mapcar (lambda (member) (member-keyword member "ACCESSKIT_ACTION_")) (enum-members "accesskit_action"))
             (ak:accesskit-actions))
      "22 actions in header order")
  (let ((setters (loop with prefix = "accesskit_node_set_"
                       for name in (declared-functions :common)
                       when (and (prefix-p prefix name) (not (uiop:string-suffix-p name "_with_length")))
                         collect (member-keyword (string-upcase name) (string-upcase prefix))))
        (properties (ak:accesskit-properties)))
    (ok (null (set-exclusive-or (append '(:actions :child-actions) (set-difference setters '(:role :tree-id)))
                                (mapcar #'car properties)))
        "a property for every setter of a node, role and tree id apart, and the two action sets")
    (ok (= (length properties) (length (remove-duplicates properties :key #'car))) "none twice")
    (ok (equal '(member :false :true :mixed) (cdr (assoc :toggled properties))) "an enum property lists its words"))
  (let ((words (ak:accesskit-roles)))
    (setf (first words) :broken)
    (ok (not (eq :broken (first (ak:accesskit-roles)))) "the answer is the caller's own list")))

(defun samples (type)
  "Values of the property TYPE and what the debug text of the node shows for each."
  (if (consp type)
      (loop for word in (rest type) collect (list word (remove #\- (string-capitalize word))))
      (ecase type
        (:flag '((t "true")))
        (:boolean '((t "true") (nil "false")))
        (:string '(("Grüße 😀" "\"Grüße 😀\"") ("" "\"\"")))
        (:id '((1 "#1")))
        (:ids '(((1) "[#1]") (#(1) "[#1]")))
        (:double '((5/2 "2.5") (-3 "-3.0") (1.5f0 "1.5")))
        (:float '((5/2 "2.5") (12 "12.0")))
        (:index '((0 "0") (70000 "70000")))
        (:color '(((1 2 3 4) "Color { red: 1, green: 2, blue: 3, alpha: 4 }")))
        (:decoration '(((:wavy 1 2 3 4)
                        "TextDecoration { style: Wavy, color: Color { red: 1, green: 2, blue: 3, alpha: 4 } }")))
        (:rect '(((1 2 3.5 4) "Rect { x0: 1.0, y0: 2.0, x1: 3.5, y1: 4.0 }")))
        (:affine '(((1 0 0 1 5 6) "Affine([1.0, 0.0, 0.0, 1.0, 5.0, 6.0])")))
        (:octets '(((1 2) "[1, 2]") (#(3) "[3]")))
        (:floats '(((0 3/2) "[0.0, 1.5]")))
        (:actions '(((:click :set-value) "[Click, SetValue]")))
        (:custom-actions
         '((((7 . "Pin") (-1 . "Mute"))
            "[CustomAction { id: 7, description: \"Pin\" }, CustomAction { id: -1, description: \"Mute\" }]"))))))

(deftest every-property-reaches-its-native-node
  (loop with bare = (single)
        for (property . type) in (ak:accesskit-properties)
        for name = (substitute #\_ #\- (string-downcase property))
        ;; :CHILDREN and :TEXT-SELECTION need other nodes: the next test has them.
        unless (member property '(:children :text-selection))
          do (ok (loop for (value text) in (samples type)
                       for shown = (single property value)
                       ;; Rust's field may have a prefix: is_hidden for hidden.
                       always (and (not (equal bare shown)) (search (format nil "~A: ~A" name text) shown)))
                 (format nil "~A" property))))

(deftest a-tree-becomes-the-native-update-it-describes
  (ok (equal
       (format nil "TreeUpdate { nodes: [~
                    (#1, Node { role: Window, children: [#2, #3], label: \"W\" }), ~
                    (#2, Node { role: TextInput, actions: [Focus], children: [#4], text_selection: TextSelection { ~
                    anchor: TextPosition { node: #4, character_index: 1 }, ~
                    focus: TextPosition { node: #4, character_index: 3 } } }), ~
                    (#3, Node { role: Button, is_expanded: false }), ~
                    (#4, Node { role: TextRun, value: \"aé😀\", character_lengths: [1, 2, 4] })], ~
                    tree: Some(TreeInfo { root: #1, toolkit_name: Some(\"cl-stack\"), toolkit_version: Some(\"1\") }), ~
                    tree_id: TreeId(00000000-0000-0000-0000-000000000000), focus: #2 }")
       (ak:accesskit-tree-debug
        (list :root 1 :focus 2 :toolkit-name "cl-stack" :toolkit-version "1"
              :nodes (list (node 1 :window :children '(2 3) :label "W")
                           (node 2 :text-input :children '(4) :actions '(:focus) :text-selection '(4 1 4 3))
                           (node 3 :button :expanded nil :label nil :disabled nil :level nil)
                           (node 4 :text-run :value "aé😀" :character-lengths '(1 2 4))))))
      "NIL leaves a property out, except for the two that can be false")
  (ok (search "focus: #1 }" (single)) "without :FOCUS the root has it")
  (ok (search "#18446744073709551615"
              (ak:accesskit-tree-debug (list :root (1- (expt 2 64)) :nodes (list (node (1- (expt 2 64)) :window)))))
      "an id has 64 bits")
  (ok (search (format nil "\"a~Cb\"" (code-char #xFFFD)) (single :label (format nil "a~Cb" (code-char #xD800))))
      "a surrogate alone, which UTF-8 cannot hold, becomes U+FFFD")
  (ok (search "\"a\\0b\"" (single :label (format nil "a~Cb" (code-char 0)))) "a NUL does not end a string"))

(deftest order-of-the-nodes-is-free-and-many-are-fine
  (let ((nodes (cons (node 1 :list :children (loop for id from 2 to 5001 collect id))
                     (loop for id from 2 to 5001 collect (node id :list-item :label (princ-to-string id))))))
    (ok (search "#5001" (ak:accesskit-tree-debug (tree nodes))))
    (ok (search "#5001" (ak:accesskit-tree-debug (tree (reverse nodes))))))
  (let ((deep (loop for id from 1 to 5000 collect (node id :group :children (and (< id 5000) (list (1+ id)))))))
    (ok (search "#5000" (ak:accesskit-tree-debug (tree deep))) "5,000 levels do not exhaust the stack"))
  (ok (quiet-counts-p)))

;;; --- requests ---

(defun request (action data-tag write)
  "What READ-ACTION-REQUEST makes of a request for node 5 built by hand after the
C layout (see *STRUCT-LAYOUTS*): WRITE fills the union, at the pointer it gets."
  (cffi:with-foreign-object (request :uint8 80)
    (dotimes (index 80) (setf (cffi:mem-aref request :uint8 index) #xFF))
    (setf (cffi:mem-ref request :uint8 0) (position action (ak:accesskit-actions))
          (cffi:mem-ref request :uint64 24) 5
          (cffi:mem-ref request :uint8 32) (if data-tag 1 0))
    (when data-tag
      (setf (cffi:mem-ref request :int32 40) data-tag)
      (funcall write (cffi:inc-pointer request 48)))
    (ak:read-action-request request)))

(deftest requests-become-plists
  (ok (equal '(:action :click :node 5) (request :click nil nil)) "without data nothing of the union is read")
  (ok (equal '(:action :custom-action :node 5 :custom-action -7)
             (request :custom-action 0 (lambda (data) (setf (cffi:mem-ref data :int32) -7)))))
  (cffi:with-foreign-string (text "Grüße 😀" :encoding :utf-8)
    (ok (equal '(:action :set-value :node 5 :value "Grüße 😀")
               (request :set-value 1 (lambda (data) (setf (cffi:mem-ref data :pointer) text))))))
  (ok (equal '(:action :set-value :node 5 :numeric-value 2.5d0)
             (request :set-value 2 (lambda (data) (setf (cffi:mem-ref data :double) 2.5d0)))))
  (ok (equal '(:action :scroll-down :node 5 :scroll-unit :page)
             (request :scroll-down 3 (lambda (data) (setf (cffi:mem-ref data :uint8) 1)))))
  (ok (equal '(:action :scroll-into-view :node 5 :scroll-hint :top-edge)
             (request :scroll-into-view 4 (lambda (data) (setf (cffi:mem-ref data :uint8) 2)))))
  (flet ((point (data) (setf (cffi:mem-aref data :double 0) 1.5d0 (cffi:mem-aref data :double 1) -2d0)))
    (ok (equal '(:action :scroll-to-point :node 5 :scroll-to-point (1.5d0 -2d0)) (request :scroll-to-point 5 #'point)))
    (ok (equal '(:action :set-scroll-offset :node 5 :set-scroll-offset (1.5d0 -2d0))
               (request :set-scroll-offset 6 #'point))))
  (ok (equal '(:action :set-text-selection :node 5 :set-text-selection (6 1 7 3))
             (request :set-text-selection 7
                      (lambda (data)
                        (loop for value in '(6 1 7 3) for index from 0
                              do (setf (cffi:mem-aref data :uint64 index) value)))))
      "the same four numbers as :TEXT-SELECTION of a node"))
