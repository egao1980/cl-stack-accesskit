(in-package #:cl-stack-accesskit.generator)

;;; Writing src/bindings.lisp from a MODEL. Nothing is decided here but which
;;; feature stands for which platform.

(defun system-file (relative)
  (asdf:system-relative-pathname "cl-stack-accesskit" relative))

(defun include-directory ()
  "The include directory of the vendored AccessKit header."
  (system-file "vendor/accesskit/include/"))

(defun bindings-file ()
  "The generated file: src/bindings.lisp of cl-stack-accesskit."
  (system-file "src/bindings.lisp"))

(defun shim-file ()
  "The generated C file: shim/accesskit-shim.c of cl-stack-accesskit."
  (system-file "shim/accesskit-shim.c"))

(defun bound-headers ()
  "A fresh list of the headers the binding covers, relative to the include directory."
  (list "accesskit.h"))

(defun header-version ()
  "The AccessKit release of the vendored header, which does not state it: the first
three numbers of the version of cl-stack-accesskit."
  (let ((numbers (uiop:split-string (asdf:component-version (asdf:find-system "cl-stack-accesskit"))
                                    :separator ".")))
    (format nil "~{~A~^.~}" (subseq numbers 0 3))))

(defun emit-package (names out)
  (format out "(cl:defpackage #:cl-stack-accesskit.ffi~%  (:use)~%")
  (format out "  (:documentation \"Generated AccessKit bindings: a function for each prototype, a constant for each enum member and a foreign struct for each struct with members of the header. Never edited by hand.\")~%")
  (format out "  (:export~{~%   #:~A~}))~%~%" names)
  (format out "(cl:in-package #:cl-stack-accesskit.ffi)~%"))

(defun emit-struct (struct out)
  (destructuring-bind (name &rest slots) struct
    (format out "~%(cffi:defcstruct ~A~:{~%  (:~A ~A~@[ :count ~D~] :offset ~D)~})~%" name slots)))

(defun binding-condition (binding)
  "The feature expression for BINDING, or NIL when it is for every platform."
  (let ((platforms (binding-platforms binding)))
    (cond ((binding-by-value-p binding) "(and windows x86-64)")
          ((rest platforms) nil)
          (t (ecase (first platforms)
               (:windows "windows")
               (:macos "darwin")
               (:unix "(and unix (not darwin))"))))))

(defun shim-condition (binding)
  "The feature expression for the shim of BINDING."
  (if (rest (binding-shim-platforms binding))
      "unix"
      (ecase (first (binding-shim-platforms binding))
        (:macos "darwin")
        (:unix "(and unix (not darwin))"))))

(defun emit-function (binding out)
  (flet ((emit (condition c-name)
           (format out "~@[#+~A~%~](cffi:defcfun (\"~A\" ~A) ~A~:{~%  (~A ~A)~})~%"
                   condition
                   c-name
                   (binding-name binding)
                   (binding-result binding)
                   (binding-parameters binding))))
    (format out "~%;; ~A~%" (binding-prototype binding))
    (when (binding-platforms binding)
      (emit (binding-condition binding) (binding-c-name binding)))
    (when (binding-shim-platforms binding)
      (emit (shim-condition binding) (shim-name (binding-c-name binding))))))

(defun emit-own-functions (model out)
  (flet ((emit-alist (function table)
           (format out "(cl:defun ~A (platform)~%" function)
           (format out "  (cl:check-type platform (cl:member :windows :macos :unix))~%")
           (format out "  (cl:loop for (name symbol . platforms) in~%")
           (format out "           '(~:{(\"~A\" ~A~{ ~(~S~)~})~:^~%             ~})~%" table)
           (format out "           when (cl:member platform platforms)~%")
           (format out "             collect (cl:cons name symbol)))~%")))
    (format out "~%;; The AccessKit release of the header these bindings were generated from.~%")
    (format out "(cl:defun accesskit-header-version ()~%  \"~A\")~%" (model-version model))
    (format out "~%;; A fresh alist of C function name and symbol: what is bound on PLATFORM, in header~%")
    (format out ";; order. The functions that pass a struct by value are for :WINDOWS on x86-64.~%")
    (emit-alist "accesskit-bindings"
                (loop for binding in (model-bindings model)
                      when (binding-platforms binding)
                        collect (list (binding-c-name binding) (binding-name binding)
                                      (binding-platforms binding))))
    (format out "~%;; The same for the functions of shim/accesskit-shim.c: on :MACOS and :UNIX each stands~%")
    (format out ";; for one that passes a struct by value, under the same symbol.~%")
    (emit-alist "accesskit-shims"
                (loop for binding in (model-bindings model)
                      when (binding-shim-platforms binding)
                        collect (list (shim-name (binding-c-name binding)) (binding-name binding)
                                      (binding-shim-platforms binding))))))

(defun emit-model (model out)
  (let ((constants (model-constants model))
        (structs (model-structs model))
        (bindings (model-bindings model)))
    (format out ";;;; Generated by cl-stack-accesskit/generator from the header of AccessKit ~A. Do not edit.~%"
            (model-version model))
    (format out ";;;; Change the generator or the vendored header, then run~%")
    (format out ";;;; (cl-stack-accesskit.generator:write-bindings-file) and commit the result.~%")
    (format out ";;;; ~D functions, ~D constants, ~D structs. Not bound:~:[ nothing~;~:*~{ ~A~^,~}~].~%~%"
            (length bindings) (length constants) (length structs) (model-unbound model))
    (emit-package (append *own-functions*
                          (mapcar #'binding-name bindings)
                          (mapcar #'first structs)
                          (mapcar #'first constants))
                  out)
    (format out "~%~:{(cl:defconstant ~A ~D)~%~}"
            (loop for (name . value) in constants collect (list name value)))
    (dolist (struct structs)
      (emit-struct struct out))
    (dolist (binding bindings)
      (emit-function binding out))
    (emit-own-functions model out)))

(defun emit-shim (model headers out)
  (format out "/* Generated by cl-stack-accesskit/generator from the header of AccessKit ~A. Do not edit.~%"
          (model-version model))
  (format out " * CFFI cannot pass a struct by value. Each function here stands for one of AccessKit that~%")
  (format out " * does, on macOS and Unix. A struct of 1, 2, 4 or 8 bytes is an unsigned integer of that~%")
  (format out " * size; a larger one is a pointer, and for a larger result the caller passes the pointer~%")
  (format out " * first and gets it back. scripts/build-accesskit.sh links this file into the library. */~%")
  (format out "~{#include \"~A\"~%~}" headers)
  (dolist (binding (model-bindings model))
    (when (binding-shim binding)
      (let ((guard (unless (rest (binding-shim-platforms binding))
                     (ecase (first (binding-shim-platforms binding))
                       (:macos "defined(ACCESSKIT_MACOS)")
                       (:unix "!defined(__APPLE__) && !defined(_WIN32)")))))
        (format out "~%~@[#if ~A~%~]~A~:[~;#endif~%~]" guard (binding-shim binding) guard)))))

(defun generate (emit stream include-directory headers version)
  "Write what EMIT, a function of a model and a stream, makes of HEADERS to STREAM."
  (write-string (with-standard-io-syntax
                    (let ((model (resolve-header (read-headers include-directory headers) version)))
                      (with-output-to-string (out)
                        (funcall emit model out))))
                stream)
  (values))

(defun generate-bindings (&key (stream *standard-output*)
                            (include-directory (include-directory))
                            (headers (bound-headers))
                            (version (header-version)))
  "Write the bindings for HEADERS (as BOUND-HEADERS gives them) of INCLUDE-DIRECTORY
to STREAM. VERSION is what ACCESSKIT-HEADER-VERSION will answer. The same headers
give the same text, with LF line ends. An error for anything in a header the rules
do not cover; nothing is written then."
  (generate #'emit-model stream include-directory headers version))

(defun generate-shim (&key (stream *standard-output*)
                        (include-directory (include-directory))
                        (headers (bound-headers))
                        (version (header-version)))
  "Write the C functions that the bindings call on macOS and Unix in place of those that
pass a struct by value. The arguments are those of GENERATE-BINDINGS."
  (generate (lambda (model out) (emit-shim model headers out))
            stream include-directory headers version))

(defun write-generated-file (file generator)
  "Replace FILE by what GENERATOR writes. The octets are written as they are, so the line
ends are LF on every system."
  (let ((text (with-output-to-string (out) (funcall generator :stream out))))
    (unless (every (lambda (char) (< (char-code char) 128)) text)
      (error "The generated text for ~A is not ASCII." file))
    (with-open-file (out (ensure-directories-exist file)
                         :direction :output :if-exists :supersede
                         :element-type '(unsigned-byte 8))
      (write-sequence (map '(vector (unsigned-byte 8)) #'char-code text) out))
    file))

(defun write-bindings-file ()
  "Replace src/bindings.lisp and shim/accesskit-shim.c by the generator's output for the
vendored header. Returns the first."
  (write-generated-file (shim-file) #'generate-shim)
  (write-generated-file (bindings-file) #'generate-bindings))
