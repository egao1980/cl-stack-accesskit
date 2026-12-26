(in-package #:cl-stack-accesskit)

;;; Trees and updates as Lisp data, and what is checked before anything native is
;;; made: every word and value, then the nodes together against the tree the
;;; adapter has. The result is a CHANGE, which native.lisp makes an update of and
;;; COMMIT-CHANGE puts into the tree. No condition holds text of the application.

;;; --- values ---

(defvar *node-id* nil
  "The id of the node that is read, for the condition; NIL outside of one.")

(defvar *property* nil
  "The property or key whose value is read, for the condition.")

(defun refuse-value (value expected)
  "VALUE is not of the type EXPECTED. The condition gets it only when it is a number
or a symbol: anything else could hold text."
  (error 'accesskit-invalid-node
         :id *node-id*
         :property *property*
         :datum (if (typep value '(or number symbol)) value (type-of value))
         :expected-type expected))

(declaim (inline expect))
(defun expect (value type)
  "VALUE when it is of TYPE."
  (if (typep value type) value (refuse-value value type)))

(defun proper-list-p (value)
  "True for a list that ends in NIL: not for a dotted one, nor for a ring."
  (loop for tail = value then (cddr tail)
        for slow = value then (cdr slow)
        for started = nil then t
        do (cond ((null tail) (return t))
                 ((or (atom tail) (and started (eq tail slow))) (return nil))
                 ((null (cdr tail)) (return t))
                 ((atom (cdr tail)) (return nil)))))

(defun property-list-p (value)
  (and (consp value) (proper-list-p value) (evenp (length value))))

(deftype node-id () '(unsigned-byte 64))

(deftype items ()
  "What a property of several values takes."
  '(and (or (satisfies proper-list-p) vector) (not string)))

(defun list-type (length)
  "The type of the lists of LENGTH."
  (loop with type = 'null
        repeat length
        do (setf type `(cons t ,type))
        finally (return type)))

(defgeneric read-value (type value)
  (:documentation "VALUE of a property of TYPE as SET-PROPERTY takes it. A wrong one is an
ACCESSKIT-INVALID-NODE. TYPE is one of ACCESSKIT-PROPERTIES, or :OCTET or
:CUSTOM-ACTION, which are parts of others."))

(defun read-fields (value &rest types)
  "The elements of the list VALUE, which has one of each of TYPES."
  (unless (and (proper-list-p value) (= (length value) (length types)))
    (refuse-value value (list-type (length types))))
  (mapcar #'read-value types value))

(defun read-items (value type)
  "The elements of the list or vector VALUE, each of TYPE, as a list."
  (map 'list (lambda (item) (read-value type item)) (expect value 'items)))

(defun read-float (value format limit)
  "The real VALUE in the float FORMAT, of which LIMIT is the largest number."
  (if (and (realp value)
           (not (and (floatp value)
                     (or (float-features:float-nan-p value) (float-features:float-infinity-p value))))
           (<= (- limit) value limit))
      (coerce value format)
      (refuse-value value `(real ,(- limit) ,limit))))

(defun surrogate-p (char)
  (<= #xD800 (char-code char) #xDFFF))

(defmethod read-value ((type cons) value)
  "TYPE is (MEMBER word...); the word becomes its number in the header."
  (or (position value (rest type)) (refuse-value value type)))

(defmethod read-value ((type (eql :flag)) value) (expect value '(eql t)))
(defmethod read-value ((type (eql :boolean)) value) (expect value 'boolean))
(defmethod read-value ((type (eql :id)) value) (expect value 'node-id))
(defmethod read-value ((type (eql :index)) value) (expect value '(unsigned-byte 64)))
(defmethod read-value ((type (eql :octet)) value) (expect value '(unsigned-byte 8)))

(defmethod read-value ((type (eql :string)) value)
  "UTF-8 has no surrogates: each becomes U+FFFD, as long in UTF-8 as it would be."
  (substitute-if (code-char #xFFFD) #'surrogate-p (expect value 'string)))

(defmethod read-value ((type (eql :double)) value)
  (read-float value 'double-float most-positive-double-float))

(defmethod read-value ((type (eql :float)) value)
  (read-float value 'single-float most-positive-single-float))

(defmethod read-value ((type (eql :ids)) value) (read-items value :id))
(defmethod read-value ((type (eql :octets)) value) (read-items value :octet))
(defmethod read-value ((type (eql :floats)) value) (read-items value :float))
(defmethod read-value ((type (eql :actions)) value) (read-items value *action-type*))
(defmethod read-value ((type (eql :custom-actions)) value) (read-items value :custom-action))

(defmethod read-value ((type (eql :custom-action)) value)
  (destructuring-bind (id . description) (expect value 'cons)
    (cons (expect id '(signed-byte 32)) (read-value :string description))))

(defmethod read-value ((type (eql :color)) value)
  (read-fields value :octet :octet :octet :octet))

(defmethod read-value ((type (eql :decoration)) value)
  (read-fields value *decoration-style-type* :octet :octet :octet :octet))

(defmethod read-value ((type (eql :rect)) value)
  (read-fields value :double :double :double :double))

(defmethod read-value ((type (eql :affine)) value)
  (read-fields value :double :double :double :double :double :double))

(defmethod read-value ((type (eql :selection)) value)
  (read-fields value :id :index :id :index))

;;; --- one node ---

(defstruct node
  "A checked node, and what the tree of an adapter keeps of it. ROLE is the number of
the role. PROPERTIES, each (property type value), hold the application's text and
go when the node is sent. REFERENCES are the ids that properties other than
:CHILDREN and :TEXT-SELECTION name. RUN-LENGTH is the number of characters of a
text run and NIL for any other role. PARENT is set when the node is in the tree."
  id role properties children references selection run-length parent)

(defun expect-plist (value)
  (expect value '(satisfies property-list-p)))

(defun check-keys (plist known)
  "Every key of PLIST is one of KNOWN."
  (loop for key in plist by #'cddr
        unless (member key known)
          do (let ((*property* (and (symbolp key) key)))
               (refuse-value key `(member ,@known)))))

(defun read-key (plist key type &key optional)
  "The value of KEY in PLIST. NIL stands for none, which only an OPTIONAL one may have."
  (let ((*property* key) (value (getf plist key)))
    (unless (and optional (null value))
      (read-value type value))))

(defun read-properties (plist)
  "The properties of the node PLIST as (property type value), in order. Of one given
twice the first counts. NIL leaves a property out unless it is a truth value."
  (let ((seen (list :id :role)))
    (loop for (property value) on plist by #'cddr
          for type = (gethash property *property-types*)
          unless (or (member property seen)
                     (progn (push property seen)
                            (and (null value) (not (eq :boolean type)))))
            collect (let ((*property* property))
                      (list property type (read-value type value))))))

(defun utf-8-length (char)
  (let ((code (char-code char)))
    (cond ((< code #x80) 1) ((< code #x800) 2) ((< code #x10000) 3) (t 4))))

(defun lengths-fit-p (lengths text)
  "True when LENGTHS, in octets of UTF-8, cut TEXT between its characters up to its end."
  (let ((index 0) (end (length text)))
    (and (every (lambda (length)
                  (and (plusp length)
                       (loop while (and (plusp length) (< index end))
                             do (decf length (utf-8-length (char text index)))
                                (incf index)
                             finally (return (zerop length)))))
                lengths)
         (= index end))))

(defun run-length (properties)
  "The number of characters of the text run with PROPERTIES, or NIL when its text and
the numbers about it do not agree."
  (flet ((value (property) (third (assoc property properties))))
    (let* ((lengths (value :character-lengths))
           (count (length lengths)))
      (and (lengths-fit-p lengths (or (value :value) ""))
           (loop for (property nil value) in properties
                 never (and (member property '(:character-positions :character-widths))
                            (/= count (length value))))
           (loop for (start next) on (value :word-starts)
                 always (< start (or next count) (1+ count)))
           count))))

(defun referenced-ids (properties)
  (loop for (property type value) in properties
        when (eq :id type)
          collect value
        when (and (eq :ids type) (not (eq :children property)))
          append value))

(defun read-node (plist)
  "The NODE that PLIST describes."
  (let ((*node-id* nil) (*property* nil))
    (expect-plist plist)
    (setf *node-id* (read-key plist :id :id))
    (let ((role (read-key plist :role *role-type*)))
      (check-keys plist *node-keys*)
      (let* ((properties (read-properties plist))
             (text-run-p (= role cl-stack-accesskit.ffi:+accesskit-role-text-run+))
             (run-length (and text-run-p (run-length properties))))
        (when (and text-run-p (null run-length))
          (refuse-tree :text-run *node-id*))
        (make-node :id *node-id*
                   :role role
                   :properties properties
                   :children (third (assoc :children properties))
                   :references (referenced-ids properties)
                   :selection (third (assoc :text-selection properties))
                   :run-length run-length)))))

;;; --- nodes together ---

(defstruct (tree (:copier nil))
  "What the library holds for an adapter. NODES maps ids to nodes."
  root focus (nodes (make-hash-table)))

(defstruct change
  "A checked update of TREE, which has no nodes yet when the whole tree is sent. NODES
are the nodes to send, LOST the ids of those that go, FOCUS the focus afterwards.
INFO is a list of the toolkit's name and version for a whole tree and NIL for an
update. The rest serves the checks: UPDATED maps ids to NODES, PARENTS maps the
children of NODES to their parents, FATES is STAYS-P's memory."
  tree nodes lost focus info
  (updated (make-hash-table)) (parents (make-hash-table)) (fates (make-hash-table)))

(defun refuse-tree (reason &rest ids)
  (error 'accesskit-invalid-tree :reason reason :ids ids))

(defun old-node (change id)
  "The node ID of the tree as it is."
  (gethash id (tree-nodes (change-tree change))))

(defun updated-node (change id)
  (gethash id (change-updated change)))

(defun new-node (change id)
  "The node ID as CHANGE leaves it, whether or not a parent still lists it."
  (or (updated-node change id) (old-node change id)))

(defun parent-after (change id)
  "The parent of the node ID after CHANGE. NIL when no node lists it."
  (or (gethash id (change-parents change))
      (let* ((old (old-node change id))
             (parent (and old (node-parent old))))
        (and parent (not (updated-node change parent)) parent))))

(defun stays-p (change id)
  "True when the node ID is in the tree after CHANGE: its parents lead to the root.
Nodes that are each other's parents are refused."
  (let* ((root (tree-root (change-tree change)))
         (fates (change-fates change))
         (path '())
         (fate (loop for current = id then (parent-after change current)
                     for known = (cond ((null current) :gone)
                                       ((eql root current) :stays)
                                       (t (gethash current fates)))
                     when (eq :open known)
                       do (refuse-tree :cycle current)
                     when known
                       return known
                     do (setf (gethash current fates) :open)
                        (push current path))))
    (dolist (node path)
      (setf (gethash node fates) fate))
    (eq :stays fate)))

(defun check-distinct-nodes (change)
  "No id twice; fills UPDATED."
  (dolist (node (change-nodes change))
    (when (updated-node change (node-id node))
      (refuse-tree :duplicate-node (node-id node)))
    (setf (gethash (node-id node) (change-updated change)) node)))

(defun check-root (change)
  (let ((root (tree-root (change-tree change))))
    (unless (new-node change root)
      (refuse-tree :missing-root root))))

(defun check-children (change)
  "Every child is a node that is there, is listed once and is not the root; fills PARENTS."
  (let ((parents (change-parents change)))
    (dolist (node (change-nodes change))
      (dolist (child (node-children node))
        (cond ((gethash child parents) (refuse-tree :duplicate-child child))
              ((eql child (tree-root (change-tree change))) (refuse-tree :cycle child))
              ((not (new-node change child)) (refuse-tree :missing-child child)))
        (setf (gethash child parents) (node-id node))))))

(defun check-orphans (change)
  "Every new node but the root is somebody's child."
  (dolist (node (change-nodes change))
    (let ((id (node-id node)))
      (unless (or (eql id (tree-root (change-tree change)))
                  (old-node change id)
                  (gethash id (change-parents change)))
        (refuse-tree :orphan-node id)))))

(defun check-rings (change)
  "A ring has a node whose parent is new."
  (loop for child being the hash-keys of (change-parents change)
        do (stays-p change child)))

(defun check-moves (change)
  "When a node moves, its old parent goes or is updated too: else both would list it."
  (loop for child being the hash-keys of (change-parents change) using (hash-value parent)
        for old = (old-node change child)
        for old-parent = (and old (node-parent old))
        when (and old-parent
                  (/= parent old-parent)
                  (not (updated-node change old-parent))
                  (stays-p change old-parent))
          do (refuse-tree :duplicate-child child)))

(defun check-focus (change)
  (unless (stays-p change (change-focus change))
    (refuse-tree :missing-focus (change-focus change))))

(defun lost-nodes (change)
  "The ids of the nodes of the tree that go: children an updated node does not list any
more and that no other lists, and what is below them."
  (let ((lost (make-hash-table))
        (candidates (loop for node in (change-nodes change)
                          for old = (old-node change (node-id node))
                          when old append (node-children old))))
    (loop while candidates
          do (let ((id (pop candidates)))
               (unless (or (stays-p change id) (gethash id lost))
                 (setf (gethash id lost) t
                       candidates (append (node-children (old-node change id)) candidates)))))
    (loop for id being the hash-keys of lost collect id)))

(defun affected-nodes (change)
  "The nodes whose references CHANGE could break: those sent, and when it takes a node
or a text away, every other one that stays and names nodes."
  (append (change-nodes change)
          (when (or (change-lost change)
                    (loop for node in (change-nodes change)
                          for old = (old-node change (node-id node))
                          thereis (and old (node-run-length old))))
            (loop for node being the hash-values of (tree-nodes (change-tree change))
                  when (and (or (node-references node) (node-selection node))
                            (not (updated-node change (node-id node)))
                            (stays-p change (node-id node)))
                    collect node))))

(defun check-references (change nodes)
  "What NODES name is there."
  (dolist (node nodes)
    (dolist (target (node-references node))
      (unless (stays-p change target)
        (refuse-tree :missing-reference (node-id node) target)))))

(defun check-selections (change nodes)
  "Each end of a text selection of NODES is a place in a text run."
  (dolist (node nodes)
    (loop for (target index) on (node-selection node) by #'cddr
          for run-length = (and (stays-p change target)
                                (node-run-length (new-node change target)))
          unless (and run-length (<= index run-length))
            do (refuse-tree :text-selection (node-id node) target))))

(defun check-change (change)
  "CHANGE when its nodes and the tree make a tree again. Nodes of it that no parent
leads to any more are not sent."
  (check-distinct-nodes change)
  (check-root change)
  (check-children change)
  (check-orphans change)
  (check-rings change)
  (check-moves change)
  (check-focus change)
  (setf (change-lost change) (lost-nodes change)
        (change-nodes change)
        (remove-if-not (lambda (node) (stays-p change (node-id node))) (change-nodes change)))
  (let ((nodes (affected-nodes change)))
    (check-references change nodes)
    (check-selections change nodes))
  change)

(defun read-nodes (plist)
  (let ((*property* :nodes))
    (map 'list #'read-node (expect (getf plist :nodes) 'items))))

(defun read-tree (plist)
  "The CHANGE that sends the whole tree PLIST."
  (check-keys (expect-plist plist) '(:root :nodes :focus :toolkit-name :toolkit-version))
  (let ((root (read-key plist :root :id)))
    (check-change
     (make-change :tree (make-tree :root root)
                  :nodes (read-nodes plist)
                  :focus (or (read-key plist :focus :id :optional t) root)
                  :info (list (read-key plist :toolkit-name :string :optional t)
                              (read-key plist :toolkit-version :string :optional t))))))

(defun read-update (plist tree)
  "The CHANGE of TREE that the update PLIST describes."
  (check-keys (expect-plist plist) '(:nodes :focus))
  (check-change
   (make-change :tree tree
                :nodes (read-nodes plist)
                :focus (or (read-key plist :focus :id :optional t) (tree-focus tree)))))

(defun commit-change (change)
  "Put CHANGE into its tree, without the properties, and return the tree."
  (let* ((tree (change-tree change))
         (nodes (tree-nodes tree)))
    (dolist (id (change-lost change))
      (remhash id nodes))
    (dolist (node (change-nodes change))
      (let ((old (gethash (node-id node) nodes)))
        (setf (node-parent node) (and old (node-parent old))
              (node-properties node) '()
              (gethash (node-id node) nodes) node)))
    (loop for child being the hash-keys of (change-parents change) using (hash-value parent)
          for node = (gethash child nodes)
          when node do (setf (node-parent node) parent))
    (setf (tree-focus tree) (change-focus change))
    tree))
