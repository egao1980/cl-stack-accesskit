(in-package #:cl-stack-accesskit)

;;; Checked Lisp data to a native accesskit_tree_update, a native request to Lisp
;;; data, and the counts of what is alive.

;;; --- ownership ---

(defvar *lock* (bt:make-lock "cl-stack-accesskit")
  "Guards *LIVE* and *ADAPTERS*, which threads of Windows use too. Nothing else is done
while it is held: no native call and no function of the caller.")

(defvar *live* (list :nodes 0 :updates 0 :requests 0)
  "How many native objects of each kind belong to this layer now.")

(defvar *adapters* (make-hash-table)
  "The adapters that are not freed, by the number their callbacks carry.")

(defun count-live (kind change)
  (bt:with-lock-held (*lock*)
    (incf (getf *live* kind) change)))

(defun accesskit-live-counts ()
  "How many native objects this layer owns now: a fresh plist (:ADAPTERS n :NODES n
:UPDATES n :REQUESTS n). All but :ADAPTERS are 0 while none of its functions runs."
  (bt:with-lock-held (*lock*)
    (list* :adapters (hash-table-count *adapters*) (copy-list *live*))))

(defmacro with-native ((variable maker free &key count) &body body)
  "BODY with VARIABLE bound to the native object that the form MAKER answers. The
function FREE gets it on every exit, unless BODY gave it away with GIVE. COUNT is its
kind in *LIVE*, if it has one."
  `(let ((,variable ,maker))
     ,@(when count `((count-live ,count 1)))
     (unwind-protect (progn ,@body)
       ,@(when count `((count-live ,count -1)))
       (when ,variable
         (,free ,variable)))))

(defmacro give (variable)
  "The native object of VARIABLE, for a function that takes it over."
  `(shiftf ,variable nil))

;;; --- values ---

(defun call-with-utf-8 (string function)
  "Call FUNCTION with a pointer to STRING in UTF-8 and the number of octets."
  (cffi:with-foreign-string ((pointer size) string :encoding :utf-8)
    (funcall function pointer (1- size))))

(defmacro with-foreign-values ((pointer type values) &body body)
  "BODY with POINTER bound to a foreign array of TYPE that holds the list VALUES."
  (let ((list (gensym "VALUES")) (value (gensym "VALUE")) (index (gensym "INDEX")))
    `(let ((,list ,values))
       (cffi:with-foreign-object (,pointer ,type (length ,list))
         (loop for ,value in ,list
               for ,index from 0
               do (setf (cffi:mem-aref ,pointer ,type ,index) ,value))
         ,@body))))

(defun take-string (pointer)
  "The Lisp string of a string that the library made, which is freed."
  (with-native (text pointer cl-stack-accesskit.ffi:accesskit-string-free)
    (cffi:foreign-string-to-lisp text :encoding :utf-8)))

(defun setter-name (property type)
  "The C function that gives a node a value of PROPERTY, or one element of the value."
  (let* ((name (substitute #\_ #\- (string-downcase property)))
         (element (string-right-trim "s" name)))
    (case type
      (:string (format nil "accesskit_node_set_~A_with_length" name))
      (:actions (format nil "accesskit_node_add_~A" element))
      (:custom-actions (format nil "accesskit_node_push_~A" element))
      (t (format nil "accesskit_node_set_~A" name)))))

(defparameter *setters*
  (loop with table = (make-hash-table :test #'eq)
        with bindings = (cl-stack-accesskit.ffi:accesskit-bindings :windows)
        for (property . type) in *properties*
        for name = (setter-name property type)
        do (setf (gethash property table)
                 (or (cdr (assoc name bindings :test #'string=))
                     (error "The binding has no ~A." name)))
        finally (return table))
  "The function of SETTER-NAME for each property.")

(defgeneric set-property (type setter node value)
  (:documentation "Give the native NODE the VALUE that READ-VALUE answered for TYPE, with the
function SETTER. A struct by value is passed as cl-stack-accesskit.ffi has it.")
  (:method (type setter node value)
    (funcall setter node value)))

(defmethod set-property ((type (eql :flag)) setter node value)
  (declare (ignore value))
  (funcall setter node))

(defmethod set-property ((type (eql :string)) setter node value)
  (call-with-utf-8 value (lambda (pointer length) (funcall setter node pointer length))))

(defmethod set-property ((type (eql :ids)) setter node value)
  (with-foreign-values (ids :uint64 value)
    (funcall setter node (length value) ids)))

(defmethod set-property ((type (eql :octets)) setter node value)
  (with-foreign-values (octets :uint8 value)
    (funcall setter node (length value) octets)))

(defmethod set-property ((type (eql :floats)) setter node value)
  (with-foreign-values (floats :float value)
    (funcall setter node (length value) floats)))

(defmethod set-property ((type (eql :color)) setter node value)
  (destructuring-bind (red green blue alpha) value
    (funcall setter node (logior red (ash green 8) (ash blue 16) (ash alpha 24)))))

(defmethod set-property ((type (eql :decoration)) setter node value)
  (with-foreign-values (decoration :uint8 value)
    (funcall setter node decoration)))

(defmethod set-property ((type (eql :rect)) setter node value)
  (with-foreign-values (rect :double value)
    (funcall setter node rect)))

(defmethod set-property ((type (eql :affine)) setter node value)
  (with-foreign-values (affine :double value)
    (funcall setter node affine)))

(defmethod set-property ((type (eql :selection)) setter node value)
  (with-foreign-values (selection :uint64 value)
    (funcall setter node selection)))

(defmethod set-property ((type (eql :actions)) setter node value)
  (dolist (action value)
    (funcall setter node action)))

(defmethod set-property ((type (eql :custom-actions)) setter node value)
  (loop for (id . description) in value
        do (with-native (action (cl-stack-accesskit.ffi:accesskit-custom-action-new id)
                                cl-stack-accesskit.ffi:accesskit-custom-action-free)
             (call-with-utf-8 description
                              (lambda (pointer length)
                                (cl-stack-accesskit.ffi:accesskit-custom-action-set-description-with-length
                                 action pointer length)))
             (funcall setter node (give action)))))

;;; --- a change to an update ---

(defun push-node (update node)
  "Make the native node of NODE and give it to UPDATE."
  (with-native (native (cl-stack-accesskit.ffi:accesskit-node-new (node-role node))
                       cl-stack-accesskit.ffi:accesskit-node-free :count :nodes)
    (loop for (property type value) in (node-properties node)
          do (set-property type (gethash property *setters*) native value))
    (cl-stack-accesskit.ffi:accesskit-tree-update-push-node update (node-id node) (give native))))

(defun set-tree-info (update root name version)
  "Give UPDATE the root and the toolkit's name and version, strings or NIL."
  (with-native (info (cl-stack-accesskit.ffi:accesskit-tree-info-new root)
                     cl-stack-accesskit.ffi:accesskit-tree-info-free)
    (when name
      (call-with-utf-8 name (lambda (pointer length)
                              (cl-stack-accesskit.ffi:accesskit-tree-info-set-toolkit-name-with-length
                               info pointer length))))
    (when version
      (call-with-utf-8 version (lambda (pointer length)
                                 (cl-stack-accesskit.ffi:accesskit-tree-info-set-toolkit-version-with-length
                                  info pointer length))))
    (cl-stack-accesskit.ffi:accesskit-tree-update-set-tree-info update (give info))))

(defun fill-update (update change)
  (when (change-info change)
    (destructuring-bind (name version) (change-info change)
      (set-tree-info update (tree-root (change-tree change)) name version)))
  (dolist (node (change-nodes change))
    (push-node update node)))

(defmacro with-native-update ((variable change) &body body)
  "BODY with VARIABLE bound to the native update of the checked CHANGE, as
WITH-NATIVE has it."
  (let ((checked (gensym "CHANGE")))
    `(let ((,checked ,change))
       (with-native (,variable (cl-stack-accesskit.ffi:accesskit-tree-update-with-capacity-and-focus
                                (length (change-nodes ,checked)) (change-focus ,checked))
                               cl-stack-accesskit.ffi:accesskit-tree-update-free :count :updates)
         (fill-update ,variable ,checked)
         ,@body))))

(defun accesskit-tree-debug (tree)
  "Check TREE as an adapter would, but for its depth, which matters only to a served tree;
make its native update, and return the text AccessKit writes for it
(accesskit_tree_update_debug). For tests and for looking. The text holds everything the
tree holds, values of fields included. With no library loaded it looks for one, and signals
ACCESSKIT-LIBRARY-NOT-FOUND as LOAD-ACCESSKIT-LIBRARY does; after CONTINUE the value is NIL."
  (let ((change (read-tree tree)))
    (when (or (accesskit-library-path) (load-accesskit-library))
      (with-accesskit-float-traps
        (with-native-update (update change)
          (take-string (cl-stack-accesskit.ffi:accesskit-tree-update-debug update)))))))

;;; --- requests ---

(defparameter *request-data* (enum-words "ACTION-DATA")
  "The kinds of data of a request. Each is a slot of accesskit_action_data too.")

(defparameter *scroll-units* (enum-words "SCROLL-UNIT"))

(defparameter *scroll-hints* (enum-words "SCROLL-HINT"))

(defun read-request-data (data)
  "The kind and the value of the native accesskit_action_data at DATA, a list."
  (let* ((type '(:struct cl-stack-accesskit.ffi:accesskit-action-data))
         (kind (nth (cffi:foreign-slot-value data type :tag) *request-data*))
         (value (cffi:foreign-slot-pointer data type kind)))
    (flet ((numbers (type count)
             (loop for index below count collect (cffi:mem-aref value type index))))
      (list kind
            (ecase kind
              (:custom-action (cffi:mem-ref value :int32))
              (:value (cffi:foreign-string-to-lisp (cffi:mem-ref value :pointer) :encoding :utf-8))
              (:numeric-value (cffi:mem-ref value :double))
              (:scroll-unit (nth (cffi:mem-ref value :uint8) *scroll-units*))
              (:scroll-hint (nth (cffi:mem-ref value :uint8) *scroll-hints*))
              ((:scroll-to-point :set-scroll-offset) (numbers :double 2))
              (:set-text-selection (numbers :uint64 4)))))))

(defun read-action-request (request)
  "The plist of the native accesskit_action_request at the pointer REQUEST:
(:ACTION action :NODE id) and, when it has data, the kind of the data and its
value. REQUEST stays the caller's and is not freed."
  (let* ((type '(:struct cl-stack-accesskit.ffi:accesskit-action-request))
         (data-type '(:struct cl-stack-accesskit.ffi:accesskit-opt-action-data))
         (data (cffi:foreign-slot-pointer request type :data)))
    (list* :action (nth (cffi:foreign-slot-value request type :action) *actions*)
           :node (cffi:foreign-slot-value request type :target-node)
           (when (cffi:foreign-slot-value data data-type :has-value)
             (read-request-data (cffi:foreign-slot-pointer data data-type :value))))))
