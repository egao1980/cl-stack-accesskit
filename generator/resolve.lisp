(in-package #:cl-stack-accesskit.generator)

;;; From C declarations to Lisp names, CFFI types and struct layouts. The layouts
;;; are those of a 64-bit C compiler. Every rule of the binding is here, and what
;;; the rules do not cover is an error.
;;;
;;; A struct passed by value, which plain CFFI cannot do, follows Microsoft's x64
;;; convention: of 1, 2, 4 or 8 bytes it is an unsigned integer of that size; a
;;; larger one is a pointer, and for a larger result the caller passes the pointer
;;; first and gets it back. On Windows x86-64 that is how the library's own functions
;;; are called. On macOS and Unix each such function has a shim, a C function that takes
;;; and answers the same and is linked into the library (shim/accesskit-shim.c), so one
;;; Lisp name has one lambda list everywhere.

(defstruct model
  "What src/bindings.lisp says, in header order. CONSTANTS: (name . integer).
STRUCTS: (name (slot type count offset)...). BINDINGS are BINDING objects. UNBOUND
are the C names of what has no binding on any platform."
  version constants structs bindings unbound)

(defstruct binding
  "A function: its C name and prototype, its Lisp name and CFFI types, PARAMETERS as
(name type), the platforms it is bound for under its own C name, and whether it passes a
struct by value. Then SHIM is the text of the C function that stands for it, and
SHIM-PLATFORMS says where it does."
  c-name prototype name result parameters platforms by-value-p shim shim-platforms)

;;; --- names ---

(defun lisp-name (c-name)
  "C-NAME in lower case, _ as -."
  (substitute #\- #\_ (string-downcase c-name)))

(defun check-distinct (names what)
  "Return NAMES. One that is there twice is an error."
  (let ((seen (make-hash-table :test #'equal)))
    (dolist (name names names)
      (when (gethash name seen)
        (error "Two ~A have the name ~A." what name))
      (setf (gethash name seen) t))))

;;; --- types ---

(defstruct (value-type (:constructor make-value-type (text size &optional (alignment size) struct-p)))
  "A type a value can have: its CFFI type as text, its size and alignment in bytes."
  text size alignment struct-p)

(defparameter *value-types*
  '(("bool" "(:boolean :uint8)" 1)
    ("int" ":int" 4) ("float" ":float" 4) ("double" ":double" 8) ("size_t" ":size" 8)
    ("uint8_t" ":uint8" 1) ("uint16_t" ":uint16" 2) ("uint32_t" ":uint32" 4) ("uint64_t" ":uint64" 8)
    ("int8_t" ":int8" 1) ("int16_t" ":int16" 2) ("int32_t" ":int32" 4) ("int64_t" ":int64" 8)
    ("HWND" ":pointer" 8) ("WPARAM" ":uint64" 8) ("LPARAM" ":int64" 8) ("LRESULT" ":int64" 8))
  "The C types the generator knows by itself: name, CFFI type and size.")

(defparameter *pointer* (make-value-type ":pointer" 8))

(defun find-type (type table where)
  "The VALUE-TYPE of the C-TYPE TYPE, or :INCOMPLETE when only a pointer to it can be
passed. WHERE names the declaration in an error."
  (let ((base (or (gethash (c-type-base type) table)
                  (error "The header does not define the type ~A before ~A." (c-type-base type) where))))
    (if (plusp (c-type-stars type)) *pointer* base)))

(defun find-value-type (type table where)
  (let ((found (find-type type table where)))
    (when (eq :incomplete found)
      (error "~A has no value to pass, in ~A." (c-type-base type) where))
    found))

;;; --- layouts ---

(defun round-up (number multiple)
  (* multiple (ceiling number multiple)))

(defgeneric lay-out (member table where)
  (:documentation "The slots of MEMBER, each (name type count offset) with the offset from the
start of MEMBER; its size; and its alignment."))

(defmethod lay-out ((member declarator) table where)
  (let ((type (find-value-type (declarator-type member) table where))
        (count (declarator-count member)))
    (values (list (list (lisp-name (declarator-name member)) (value-type-text type) count 0))
            (* (or count 1) (value-type-size type))
            (value-type-alignment type))))

(defmethod lay-out ((member aggregate) table where)
  (let ((slots '()) (end 0) (alignment 1))
    (dolist (inner (aggregate-members member))
      (multiple-value-bind (inner-slots size inner-alignment) (lay-out inner table where)
        (let ((start (ecase (aggregate-kind member)
                       (:struct (round-up end inner-alignment))
                       (:union 0))))
          (loop for (name type count offset) in inner-slots
                do (push (list name type count (+ start offset)) slots))
          (setf end (max end (+ start size))
                alignment (max alignment inner-alignment)))))
    (values (nreverse slots) (round-up end alignment) alignment)))

(defun resolve-types (declarations)
  "The table of the types of DECLARATIONS by C name, and the structs as a MODEL has them."
  (let ((table (make-hash-table :test #'equal)) (structs '()))
    (flet ((note (name type)
             (when (gethash name table)
               (error "The type ~A is defined twice." name))
             (setf (gethash name table) type)))
      (loop for (name . arguments) in *value-types*
            do (note name (apply #'make-value-type arguments)))
      (note "void" :incomplete)
      (note "char" :incomplete)
      (dolist (c-declaration declarations)
        (let ((name (c-declaration-name c-declaration)))
          (typecase c-declaration
            (opaque (note name :incomplete))
            (alias (note name (find-type (alias-type c-declaration) table name)))
            (struct
             (multiple-value-bind (slots size alignment) (lay-out (struct-aggregate c-declaration) table name)
               (check-distinct (mapcar #'first slots) (format nil "members of ~A" name))
               (note name (make-value-type (format nil "(:struct ~A)" (lisp-name name)) size alignment t))
               (push (cons (lisp-name name) slots) structs)))))))
    (values table (nreverse structs))))

;;; --- functions ---

(defun c-type-text (type)
  (format nil "~:[~;const ~]~A~@[ ~A~]" (c-type-const-p type) (c-type-base type)
          (when (plusp (c-type-stars type))
            (make-string (c-type-stars type) :initial-element #\*))))

(defun prototype-text (prototype)
  "The prototype in one normal form, for a comment."
  (format nil "~A ~A(~:[void~;~:*~{~A~^, ~}~])"
          (c-type-text (prototype-result prototype))
          (prototype-name prototype)
          (loop for parameter in (prototype-parameters prototype)
                collect (format nil "~A ~A"
                                (c-type-text (declarator-type parameter))
                                (declarator-name parameter)))))

(defun passed-type (type)
  "The CFFI type, as text, in which a value of the VALUE-TYPE TYPE is passed."
  (cond ((not (value-type-struct-p type)) (value-type-text type))
        ((member (value-type-size type) '(1 2 4 8)) (format nil ":uint~D" (* 8 (value-type-size type))))
        (t ":pointer")))

(defun string-type-p (type)
  "True for const char *."
  (and (string= "char" (c-type-base type)) (= 1 (c-type-stars type)) (c-type-const-p type)))

(defun void-type-p (type)
  (and (string= "void" (c-type-base type)) (zerop (c-type-stars type))))

(defun declared-platforms (platform)
  "The platforms that have a function declared for PLATFORM."
  (if (eq :common platform) '(:windows :macos :unix) (list platform)))

(defun shim-name (c-name)
  (concatenate 'string "cl_stack_" c-name))

(defun shim-text (prototype result types)
  "The C function that stands for PROTOTYPE, whose result and parameters are of the
VALUE-TYPEs RESULT (NIL for void) and TYPES, and takes its structs as PASSED-TYPE says."
  (labels ((struct-p (type) (and type (value-type-struct-p type)))
           (integer-text (type)
             (let ((passed (passed-type type)))
               (unless (string= ":pointer" passed)
                 (format nil "~A_t" (subseq passed 1)))))
           (parameter-text (parameter type)
             (let ((c-type (c-type-text (declarator-type parameter)))
                   (name (declarator-name parameter)))
               (cond ((not (struct-p type)) (format nil "~A ~A" c-type name))
                     ((integer-text type) (format nil "~A ~A" (integer-text type) name))
                     (t (format nil "const ~A *~A" c-type name)))))
           (argument-text (parameter type)
             (let ((name (declarator-name parameter)))
               (cond ((not (struct-p type)) name)
                     ((integer-text type)
                      (format nil "((union { ~A bits; ~A value; }){ .bits = ~A }).value"
                              (integer-text type) (c-type-text (declarator-type parameter)) name))
                     (t (format nil "*~A" name))))))
    (let* ((parameters (prototype-parameters prototype))
           (result-text (c-type-text (prototype-result prototype)))
           (result-integer (and (struct-p result) (integer-text result)))
           (result-pointer-p (and (struct-p result) (not result-integer)))
           (call (format nil "~A(~{~A~^, ~})" (prototype-name prototype)
                         (mapcar #'argument-text parameters types))))
      (format nil "~A ~A(~{~A~^, ~}) {~%~A}~%"
              (cond (result-integer result-integer)
                    (result-pointer-p (format nil "~A *" result-text))
                    (t result-text))
              (shim-name (prototype-name prototype))
              (append (when result-pointer-p (list (format nil "~A *result" result-text)))
                      (mapcar #'parameter-text parameters types))
              (cond (result-integer
                     (format nil "  union { ~A bits; ~A value; } result = { .bits = 0 };~%  result.value = ~A;~%  return result.bits;~%"
                             result-integer result-text call))
                    (result-pointer-p (format nil "  *result = ~A;~%  return result;~%" call))
                    (result (format nil "  return ~A;~%" call))
                    (t (format nil "  ~A;~%" call)))))))

(defun resolve-function (prototype table)
  (let* ((name (prototype-name prototype))
         (result (unless (void-type-p (prototype-result prototype))
                   (find-value-type (prototype-result prototype) table name)))
         (result-text (if result (passed-type result) ":void"))
         (types (loop for parameter in (prototype-parameters prototype)
                      collect (find-value-type (declarator-type parameter) table name)))
         (parameters (loop for parameter in (prototype-parameters prototype)
                           for type in types
                           collect (list (lisp-name (declarator-name parameter))
                                         (if (string-type-p (declarator-type parameter))
                                             ":string"
                                             (passed-type type)))))
         (by-value-p (and (some #'value-type-struct-p (if result (cons result types) types)) t))
         (platforms (declared-platforms (prototype-platform prototype)))
         (shim-platforms (and by-value-p (remove :windows platforms))))
    (when (and result (value-type-struct-p result) (string= ":pointer" result-text))
      (push (list "result" ":pointer") parameters))
    (check-distinct (mapcar #'first parameters) (format nil "parameters of ~A" name))
    (make-binding :c-name name
                  :prototype (prototype-text prototype)
                  :name (lisp-name name)
                  :result result-text
                  :parameters parameters
                  :platforms (if by-value-p (set-difference platforms shim-platforms) platforms)
                  :by-value-p by-value-p
                  :shim (when shim-platforms (shim-text prototype result types))
                  :shim-platforms shim-platforms)))

;;; --- the whole header ---

(defparameter *own-functions* '("accesskit-bindings" "accesskit-shims" "accesskit-header-version")
  "The functions of the generated package that are not bindings.")

(defun resolve-constants (declarations)
  "The enum members of DECLARATIONS as (name . integer)."
  (loop for c-declaration in declarations
        when (enumeration-p c-declaration)
          append (loop for member in (enumeration-members c-declaration)
                       for value from 0
                       collect (cons (format nil "+~A+" (lisp-name member)) value))))

(defun resolve-header (declarations version)
  "The MODEL of DECLARATIONS."
  (multiple-value-bind (table structs) (resolve-types declarations)
    (let* ((constants (resolve-constants declarations))
           (bindings (loop for c-declaration in declarations
                           when (prototype-p c-declaration)
                             collect (resolve-function c-declaration table)))
           (variables (remove-if-not #'foreign-variable-p declarations)))
      (check-distinct (append *own-functions*
                              (mapcar #'binding-name bindings)
                              (mapcar #'first structs)
                              (mapcar #'first constants))
                      "declarations")
      (make-model :version version
                  :constants constants
                  :structs structs
                  :bindings bindings
                  :unbound (mapcar #'c-declaration-name variables)))))
