(in-package #:cl-stack-accesskit/tests)

;;; Helpers of the contract tests (slice UI5, on macOS and Linux slice UI6). They use public
;;; names only. The window and its client are in window.lisp for Windows, window-macos.lisp
;;; and window-unix.lisp, with the same names.

(defvar *zero* 0d0 "A zero the compiler cannot fold, for the float-trap test.")

(defvar *sink* nil "Where a test stores a value it does not use, so that the call cannot be dropped.")

(defun system-file (relative)
  (merge-pathnames relative (asdf:system-source-directory "cl-stack-accesskit")))

(defun prefix-p (prefix string)
  (and (<= (length prefix) (length string)) (string= prefix string :end2 (length prefix))))

(defun condition-of (function)
  "The error FUNCTION signals, or NIL."
  (handler-case (progn (setf *sink* (funcall function)) nil)
    (error (condition) condition)))

(defmacro condition-from (&body body)
  `(condition-of (lambda () ,@body)))

;;; --- files and directories ---

(defun call-with-empty-directory (function)
  "Call FUNCTION with the truename of a new empty directory, removed afterwards."
  (let ((directory (uiop:ensure-directory-pathname
                    (format nil "~Acl-stack-accesskit-~36R-~36R"
                            (uiop:native-namestring (uiop:temporary-directory))
                            (get-universal-time) (random (expt 36 6) (make-random-state t))))))
    (ensure-directories-exist directory)
    (unwind-protect (funcall function (truename directory))
      (uiop:delete-directory-tree directory :validate t :if-does-not-exist :ignore))))

(defun overlay-directories ()
  "Where the contract lets the library come from."
  (loop for directory in (append (and (uiop:getenvp "CL_STACK_ACCESSKIT_NATIVE")
                                      (list (uiop:ensure-directory-pathname (uiop:getenv "CL_STACK_ACCESSKIT_NATIVE"))))
                                 (list (system-file "native/")
                                       (system-file (format nil "lib/~A/" (ak:accesskit-platform)))))
        when (uiop:directory-exists-p directory) collect (truename directory)))

;;; --- the vendored header ---

(defun header-lines ()
  "The lines of accesskit.h without its comments."
  (let ((text (remove #\Return (uiop:read-file-string (system-file "vendor/accesskit/include/accesskit.h")
                                                      :external-format :utf-8))))
    (uiop:split-string
     (with-output-to-string (out)
       (loop with start = 0
             for open = (search "/*" text :start2 start)
             do (write-string text out :start start :end open)
             while open
             do (setf start (+ 2 (search "*/" text :start2 open)))))
     :separator '(#\Newline))))

(defun condition-word (line)
  "What the #if LINE is about."
  (loop for (word . text) in '((:c++ . "ifdef __cplusplus") (:android . "__ANDROID__") (:ios . "ACCESSKIT_IOS")
                               (:apple . "__APPLE__") (:windows . "_WIN32") (:macos . "defined(ACCESSKIT_MACOS)")
                               (:unix . "__linux__"))
        when (search text line) return word))

(defun header-text (&rest platforms)
  "The header's declarations as one string: those under no condition when
PLATFORMS has :COMMON, and those under the condition of each other platform."
  (with-output-to-string (out)
    (let ((stack '()) (continued nil))
      (dolist (line (header-lines))
        (let ((directive (or continued (and (plusp (length line)) (char= #\# (char line 0))))))
          (cond (directive
                 (cond (continued)
                       ((prefix-p "#if" line) (push (condition-word line) stack))
                       ((prefix-p "#endif" line) (pop stack)))
                 (setf continued (and (plusp (length line)) (char= #\\ (char line (1- (length line)))))))
                (t (let ((platform (or (find-if #'identity stack) :common)))
                     (when (member platform platforms)
                       (write-line line out))))))))))

(defun name-char-p (char)
  (or (alphanumericp char) (char= char #\_)))

(defun declared-functions (&rest platforms)
  "The C names of the prototypes of the header for PLATFORMS, in header order: an
accesskit_ word right before a parenthesis."
  (let ((text (apply #'header-text platforms)))
    (loop with start = 0
          for paren = (position #\( text :start start)
          while paren
          for begin = (let ((before (position-if-not #'name-char-p text :end paren :from-end t)))
                        (if before (1+ before) 0))
          for name = (subseq text begin paren)
          when (prefix-p "accesskit_" name) collect name
            do (setf start (1+ paren)))))

(defvar *prototypes* nil "The header's declarations of every platform, read once.")

(defun prototype-of (name)
  "The text of the prototype of the C function NAME, white space made one space."
  (let* ((text (or *prototypes* (setf *prototypes* (header-text :common :windows :macos :unix))))
         (at (search (format nil "~A(" name) text))
         (begin (1+ (or (position-if (lambda (char) (find char ";}")) text :end at :from-end t) -1)))
         (words (remove "" (uiop:split-string (subseq text begin (position #\; text :start at))
                                              :separator '(#\Space #\Newline))
                        :test #'string=)))
    (format nil "~{~A~^ ~}" words)))

(defun enum-members (name)
  "The members of 'enum NAME {' of the header, in order: every one counts from 0."
  (let* ((text (header-text :common))
         (at (loop for found = (search (format nil "enum ~A" name) text)
                     then (search (format nil "enum ~A" name) text :start2 (1+ found))
                   unless (name-char-p (char text (+ found 5 (length name)))) return found))
         (open (position #\{ text :start at)))
    (loop for word in (uiop:split-string (subseq text (1+ open) (position #\} text :start open)) :separator '(#\,))
          for member = (string-trim '(#\Space #\Newline) word)
          when (plusp (length member)) collect member)))

(defun member-keyword (member prefix)
  "ACCESSKIT_ROLE_LIST_ITEM without its prefix ACCESSKIT_ROLE_: :LIST-ITEM."
  (intern (substitute #\- #\_ (subseq member (length prefix))) :keyword))

(defun ffi-symbol (name)
  "The external symbol NAME of CL-STACK-ACCESSKIT.FFI, or NIL. The package holds
nothing but the generated names, and a test must be able to ask for one that may
be missing."
  (do-external-symbols (symbol '#:cl-stack-accesskit.ffi)
    (when (string-equal name (symbol-name symbol)) (return symbol))))

(defun ffi-call (name &rest arguments)
  "Call the binding of the C function NAME."
  (apply (or (ffi-symbol (substitute #\- #\_ name)) (error "~A is not bound." name)) arguments))

(defun lisp-name (c-name)
  (string-upcase (substitute #\- #\_ c-name)))

;;; --- trees ---

(defun node (id role &rest properties)
  (list* :id id :role role properties))

(defun tree (nodes &rest more)
  (list* :root 1 :nodes nodes more))

(defun form-nodes (&key (name "Ada") (checked nil) (volume 5) (more '()))
  "The nodes of a small form. Every node a client looks for has an author id."
  (list* (node 1 :window :label "Settings" :author-id "form" :bounds '(0 0 400 300)
                         :children (append '(2 3 4 5 6) (loop for node in more collect (getf node :id))))
         (node 2 :button :label "Save" :author-id "save" :bounds '(10 20 110 50) :actions '(:click :focus))
         (node 3 :check-box :label "Sound" :author-id "sound" :toggled (if checked :true :false)
                            :bounds '(10 60 110 90) :actions '(:click :focus))
         (node 4 :text-input :label "Name" :value name :author-id "name" :bounds '(10 100 210 130)
                             :actions '(:focus :set-value :replace-selected-text))
         (node 5 :slider :label "Volume" :author-id "volume" :numeric-value volume :min-numeric-value 0
                         :max-numeric-value 10 :numeric-value-step 1 :bounds '(10 140 210 170)
                         :actions '(:focus :set-value))
         (node 6 :button :label "Delete" :author-id "delete" :disabled t :bounds '(10 180 110 210))
         more))

(defun form-tree (&rest arguments)
  (tree (apply #'form-nodes arguments) :focus 2))

(defun reason-of (tree)
  "The reason TREE is refused for, or the condition when it is another one, or NIL."
  (let ((condition (condition-from (ak:accesskit-tree-debug tree))))
    (if (typep condition 'ak:accesskit-invalid-tree)
        (ak:accesskit-invalid-tree-reason condition)
        condition)))

(defun seconds ()
  (/ (get-internal-real-time) internal-time-units-per-second))

(defun quiet-counts-p ()
  "No native object of the Lisp layer is waiting for its end, adapters aside."
  (let ((counts (ak:accesskit-live-counts)))
    (and (eql 0 (getf counts :nodes)) (eql 0 (getf counts :updates)) (eql 0 (getf counts :requests)))))

(defun collect-garbage ()
  "A garbage collection now, which stops every Lisp thread."
  #+sbcl (sb-ext:gc)
  #-sbcl (setf *sink* (make-array 10000000)))

(defun child-registry ()
  "A source registry with exactly the systems of this image, for a child."
  `(:source-registry
    ,@(loop for directory in (remove-duplicates
                              (loop for name in (asdf:already-loaded-systems)
                                    for system = (asdf:registered-system name)
                                    for directory = (and system (asdf:system-source-directory system))
                                    when directory collect (uiop:native-namestring directory))
                              :test #'string-equal)
            collect `(:directory ,directory))
    :ignore-inherited-configuration))

(defun run-child (code &key (seconds 60))
  "Run CODE, a string of forms read in this package, in a new Lisp with these
tests loaded. Its exit code, or :TIMEOUT when it was still running after SECONDS
and was stopped; and what it printed, errors included. It prints READY once
everything is loaded, and DONE when CODE came to its end. Windows is told to show
no error box for it."
  (uiop:with-temporary-file (:pathname output)
    (uiop:with-temporary-file (:stream out :pathname file :type "lisp" :external-format :utf-8)
      (with-standard-io-syntax
        (format out "(require :asdf)~%(asdf:initialize-source-registry '~S)~%" (child-registry)))
      (format out "(let ((*standard-output* (make-broadcast-stream)) (*error-output* (make-broadcast-stream)))
  (handler-bind ((warning #'muffle-warning)) (asdf:load-system \"cl-stack-accesskit/tests\")))
(in-package #:cl-stack-accesskit/tests)
(user32 \"SetErrorMode\" :uint32 :uint32 3)
(progn (write-line \"READY\") (finish-output))
~A
(progn (write-line \"DONE\") (finish-output))
(uiop:quit 0 nil)~%" code)
      (finish-output out)
      (close out)
      (let* ((child (uiop:launch-program (list (uiop:native-namestring sb-ext:*runtime-pathname*)
                                               "--core" (uiop:native-namestring sb-ext:*core-pathname*)
                                               "--noinform" "--no-sysinit" "--no-userinit" "--disable-debugger"
                                               "--load" (uiop:native-namestring file))
                                         :output output :if-output-exists :supersede :error-output :output))
             (exit (loop with end = (+ (get-universal-time) seconds)
                         while (uiop:process-alive-p child)
                         when (> (get-universal-time) end)
                           do (uiop:terminate-process child :urgent t)
                              (uiop:wait-process child)
                              (return :timeout)
                         do (sleep 1/20)
                         finally (return (uiop:wait-process child)))))
        (values exit (remove #\Return (uiop:read-file-string output)))))))
