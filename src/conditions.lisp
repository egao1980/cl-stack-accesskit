(in-package #:cl-stack-accesskit)

;;; Conditions of the binding (CLHS 9). Restarts are established where the
;;; condition is signalled. No condition holds a string of a tree: a label or a
;;; value can be private, and conditions end in logs.

(define-condition accesskit-error (error) ()
  (:documentation "The root of the errors cl-stack-accesskit signals."))

(define-condition accesskit-library-not-found (accesskit-error)
  ((platform :initarg :platform :reader accesskit-library-not-found-platform
             :documentation "The overlay pair of this image, such as \"windows-amd64\".")
   (overlay :initarg :overlay :reader accesskit-library-not-found-overlay
            :documentation "The overlay directory of this platform, such as \"lib/windows-amd64/\".")
   (tried :initarg :tried :reader accesskit-library-not-found-tried
          :documentation "The pathnames that were looked for, in search order."))
  (:documentation "No AccessKit library file where the search looked. Restarts: USE-VALUE (a library file to load), RETRY (search again), CONTINUE (go on without the library).")
  (:report (lambda (condition stream)
             (format stream "The AccessKit library of system cl-stack-accesskit was not found for platform ~A (overlay ~A).~%Files tried:~{~%  ~A~}"
                     (accesskit-library-not-found-platform condition)
                     (accesskit-library-not-found-overlay condition)
                     (mapcar #'uiop:native-namestring
                             (accesskit-library-not-found-tried condition))))))

(define-condition accesskit-library-already-loaded (accesskit-error)
  ((loaded :initarg :loaded :reader accesskit-library-already-loaded-loaded
           :documentation "The pathname of the library this image holds.")
   (requested :initarg :requested :reader accesskit-library-already-loaded-requested
              :documentation "The pathname that was asked for."))
  (:documentation "A second, different AccessKit library file was asked for. One image holds one library.")
  (:report (lambda (condition stream)
             (format stream "The AccessKit library ~A is loaded already; ~A was not loaded."
                     (uiop:native-namestring (accesskit-library-already-loaded-loaded condition))
                     (uiop:native-namestring (accesskit-library-already-loaded-requested condition))))))

(define-condition accesskit-version-mismatch (accesskit-error)
  ((expected :initarg :expected :reader accesskit-version-mismatch-expected
             :documentation "The version asked for: by default the one the binding was generated for.")
   (actual :initarg :actual :reader accesskit-version-mismatch-actual
           :documentation "The version the loaded library states, or \"unknown\" when it has no cl_stack_accesskit_version."))
  (:documentation "The loaded AccessKit library is not the version asked for. Restart: CONTINUE (use the loaded library).")
  (:report (lambda (condition stream)
             (format stream "The loaded AccessKit library is version ~A, and version ~A was expected."
                     (accesskit-version-mismatch-actual condition)
                     (accesskit-version-mismatch-expected condition)))))

(define-condition accesskit-invalid-node (accesskit-error type-error)
  ((id :initarg :id :initform nil :reader accesskit-invalid-node-id
       :documentation "The node's id, or NIL when the id itself is missing or wrong, or the data is a tree's and not a node's.")
   (property :initarg :property :initform nil :reader accesskit-invalid-node-property
             :documentation "The keyword whose value is wrong, or the unknown keyword itself; NIL when the data is no property list."))
  (:documentation "A node, a tree or an update holds a word or a value the format does not have. TYPE-ERROR-DATUM is the value when it is a number or a symbol; of anything else it is the type only, so that no text of a tree is kept.")
  (:report (lambda (condition stream)
             (format stream "In an accessibility tree, node ~A: ~S is not valid~@[ for ~S~]; expected ~S."
                     (accesskit-invalid-node-id condition)
                     (type-error-datum condition)
                     (accesskit-invalid-node-property condition)
                     (type-error-expected-type condition)))))

(define-condition accesskit-invalid-tree (accesskit-error)
  ((reason :initarg :reason :reader accesskit-invalid-tree-reason
           :documentation "One of :DUPLICATE-NODE :DUPLICATE-CHILD :MISSING-ROOT :MISSING-CHILD :ORPHAN-NODE :CYCLE :MOVED-TEXT-RUN :MISSING-FOCUS :MISSING-REFERENCE :TEXT-RUN :TEXT-SELECTION :LINE-LINK :DEPTH.")
   (ids :initarg :ids :reader accesskit-invalid-tree-ids
        :documentation "The ids of the nodes concerned, a list."))
  (:documentation "The nodes are valid one by one and do not make a tree. AccessKit ends the process for it, now or when a client reads the node, or answers wrongly. Restart of UPDATE-ACCESSKIT-ADAPTER: CONTINUE (send nothing).")
  (:report (lambda (condition stream)
             (format stream "The accessibility tree is not valid: ~A~{ ~D~}."
                     (accesskit-invalid-tree-reason condition)
                     (accesskit-invalid-tree-ids condition)))))

(define-condition accesskit-adapter-error (accesskit-error)
  ((reason :initarg :reason :reader accesskit-adapter-error-reason
           :documentation "One of :NO-WINDOW :OTHER-PROCESS :WRONG-THREAD :WINDOW-VISIBLE :WINDOW-HAS-ADAPTER :FREED :BUSY; :LIBRARY-MISSING where AccessKit has a library and none is loaded: LOAD-ACCESSKIT-LIBRARY loads one, then an adapter can be made; :UNSUPPORTED-PLATFORM where AccessKit has no library, linux-arm64 for example; or :EXIT, which is never signalled: the last error of an adapter whose tree, action or wanted function was left without an error, by a THROW for example.")
   (adapter :initarg :adapter :initform nil :reader accesskit-adapter-error-adapter
            :documentation "The adapter, or NIL when it was being made."))
  (:documentation "An adapter cannot be made or used so. AccessKit would end the process or corrupt it. Restart: CONTINUE (do nothing and return NIL).")
  (:report (lambda (condition stream)
             (if (eq :exit (accesskit-adapter-error-reason condition))
                 (format stream "A function of the accessibility adapter was left without an error; the exit was stopped.")
                 (format stream "The accessibility adapter cannot be made or used so: ~A."
                         (accesskit-adapter-error-reason condition))))))
