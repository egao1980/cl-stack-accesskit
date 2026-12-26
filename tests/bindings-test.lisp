(in-package #:cl-stack-accesskit/tests)

;;; The generated bindings against the vendored header: what is bound, its
;;; names, its constants, its layouts, and the rules of the generator.

(defun by-value-p (name)
  "The C function NAME takes or answers a struct by value."
  (let ((words (uiop:split-string (prototype-of name) :separator '(#\Space #\())))
    (loop for (word type next) on words
          thereis (and (string= word "struct") type next
                       (not (uiop:string-suffix-p type "*"))
                       (not (uiop:string-prefix-p "*" next))))))

(deftest vendored-header-is-the-pinned-one
  (with-open-file (in (system-file "vendor/accesskit/include/accesskit.h") :element-type '(unsigned-byte 8))
    (ok (= 108341 (file-length in)) "accesskit.h of 0.24.0, byte for byte as in the archive"))
  (ok (= 448 (length (declared-functions :common :windows))) "448 functions for Windows"))

(deftest every-windows-prototype-is-bound-and-resolves
  (let ((bindings (ffi:accesskit-bindings :windows))
        (declared (declared-functions :common :windows)))
    (ok (equal (sort (copy-list declared) #'string<) (sort (mapcar #'car bindings) #'string<))
        "exactly the functions of the header")
    (ok (every (lambda (binding)
                 (and (string= (lisp-name (car binding)) (symbol-name (cdr binding)))
                      (eq (cdr binding) (ffi-symbol (symbol-name (cdr binding))))))
               bindings)
        "the Lisp name is the C name with hyphens, and it is exported")
    #+(and windows x86-64)
    (progn
      (ok (null (remove-if (lambda (binding) (fboundp (cdr binding))) bindings)) "every one is a function")
      (ok (null (remove-if (lambda (binding) (cffi:foreign-symbol-pointer (car binding))) bindings))
          "every one is in the library"))))

(deftest other-platforms-are-declared-without-structs-by-value
  (loop for (platform . count) in '((:macos . 339) (:unix . 328))
        for names = (mapcar #'car (ffi:accesskit-bindings platform))
        do (ok (= count (length names)))
           (ok (equal (sort (remove-if #'by-value-p (declared-functions :common platform)) #'string<)
                      (sort names #'string<))
               (format nil "~A: the header's functions, those that pass a struct by value left out" platform))))

(defparameter *enums*
  '(("accesskit_action_data_Tag" . 8) ("accesskit_vertical_offset" . 2) ("accesskit_toggled" . 3)
    ("accesskit_text_direction" . 4) ("accesskit_text_decoration_style" . 5) ("accesskit_text_align" . 4)
    ("accesskit_sort_direction" . 3) ("accesskit_scroll_unit" . 2) ("accesskit_scroll_hint" . 6)
    ("accesskit_role" . 182) ("accesskit_orientation" . 2) ("accesskit_live" . 3) ("accesskit_list_style" . 6)
    ("accesskit_invalid" . 3) ("accesskit_has_popup" . 5) ("accesskit_auto_complete" . 3)
    ("accesskit_aria_current" . 7) ("accesskit_action" . 22))
  "The enums of the header and how many members each has.")

(deftest constants-match-the-header
  (loop for (name . count) in *enums*
        for members = (enum-members name)
        do (ok (and (= count (length members))
                    (loop for member in members
                          for value from 0
                          for symbol = (ffi-symbol (format nil "+~A+" (lisp-name member)))
                          always (and symbol (constantp symbol) (eql value (symbol-value symbol)))))
               (format nil "~A: ~D constants" name count))))

(defparameter *struct-layouts*
  '(("accesskit_node_ids" 16 ("length" 0) ("values" 8))
    ("accesskit_opt_node_id" 16 ("has_value" 0) ("value" 8))
    ("accesskit_tree_id" 16 ("bytes" 0))
    ("accesskit_opt_tree_id" 17 ("has_value" 0) ("value" 1))
    ("accesskit_opt_double" 16 ("has_value" 0) ("value" 8))
    ("accesskit_opt_float" 8 ("has_value" 0) ("value" 4))
    ("accesskit_opt_index" 16 ("has_value" 0) ("value" 8))
    ("accesskit_color" 4 ("red" 0) ("green" 1) ("blue" 2) ("alpha" 3))
    ("accesskit_opt_color" 5 ("has_value" 0) ("value" 1))
    ("accesskit_text_decoration" 5 ("style" 0) ("color" 1))
    ("accesskit_opt_text_decoration" 6 ("has_value" 0) ("value" 1))
    ("accesskit_lengths" 16 ("length" 0) ("values" 8))
    ("accesskit_opt_coords" 24 ("has_value" 0) ("length" 8) ("values" 16))
    ("accesskit_opt_bool" 2 ("has_value" 0) ("value" 1))
    ("accesskit_opt_invalid" 2 ("has_value" 0) ("value" 1))
    ("accesskit_opt_toggled" 2 ("has_value" 0) ("value" 1))
    ("accesskit_opt_live" 2 ("has_value" 0) ("value" 1))
    ("accesskit_opt_text_direction" 2 ("has_value" 0) ("value" 1))
    ("accesskit_opt_orientation" 2 ("has_value" 0) ("value" 1))
    ("accesskit_opt_sort_direction" 2 ("has_value" 0) ("value" 1))
    ("accesskit_opt_aria_current" 2 ("has_value" 0) ("value" 1))
    ("accesskit_opt_auto_complete" 2 ("has_value" 0) ("value" 1))
    ("accesskit_opt_has_popup" 2 ("has_value" 0) ("value" 1))
    ("accesskit_opt_list_style" 2 ("has_value" 0) ("value" 1))
    ("accesskit_opt_text_align" 2 ("has_value" 0) ("value" 1))
    ("accesskit_opt_vertical_offset" 2 ("has_value" 0) ("value" 1))
    ("accesskit_affine" 48 ("_0" 0))
    ("accesskit_rect" 32 ("x0" 0) ("y0" 8) ("x1" 16) ("y1" 24))
    ("accesskit_opt_rect" 40 ("has_value" 0) ("value" 8))
    ("accesskit_text_position" 16 ("node" 0) ("character_index" 8))
    ("accesskit_text_selection" 32 ("anchor" 0) ("focus" 16))
    ("accesskit_opt_text_selection" 40 ("has_value" 0) ("value" 8))
    ("accesskit_custom_actions" 16 ("length" 0) ("values" 8))
    ("accesskit_point" 16 ("x" 0) ("y" 8))
    ;; The union of accesskit_action_data has no name in C: its members are slots of the struct.
    ("accesskit_action_data" 40 ("tag" 0) ("custom_action" 8) ("value" 8) ("numeric_value" 8) ("scroll_unit" 8)
     ("scroll_hint" 8) ("scroll_to_point" 8) ("set_scroll_offset" 8) ("set_text_selection" 8))
    ("accesskit_opt_action_data" 48 ("has_value" 0) ("value" 8))
    ("accesskit_action_request" 80 ("action" 0) ("target_tree" 1) ("target_node" 24) ("data" 32))
    ("accesskit_vec2" 16 ("x" 0) ("y" 8))
    ("accesskit_size" 16 ("width" 0) ("height" 8))
    #+windows ("accesskit_opt_lresult" 16 ("has_value" 0) ("value" 8)))
  "Size and offsets as sizeof and offsetof of the C compiler printed them (MSVC, x64).")

(deftest struct-layouts-are-the-c-layouts
  (loop for (name size . slots) in *struct-layouts*
        for type = (list :struct (ffi-symbol (lisp-name name)))
        do (ok (and (second type)
                    (= size (cffi:foreign-type-size type))
                    (= (length slots) (length (cffi:foreign-slot-names type)))
                    (loop for (slot offset) in slots
                          always (= offset (cffi:foreign-slot-offset type (intern (lisp-name slot) :keyword)))))
               name)))

#+(and windows x86-64)
(deftest structs-by-value-cross-as-the-abi-has-them
  (let ((node (ffi-call "accesskit_node_new" 0)))
    (unwind-protect
         (progn
           (testing "a struct of 32 bytes: a pointer in, a pointer to the result first out"
             (cffi:with-foreign-objects ((rect :double 4) (result :uint8 40))
               (dotimes (index 4) (setf (cffi:mem-aref rect :double index) (+ index 0.5d0)))
               (ffi-call "accesskit_node_set_bounds" node rect)
               (let ((answer (ffi-call "accesskit_node_bounds" result node)))
                 (ok (cffi:pointer-eq answer result) "the function answers the pointer it was given"))
               (ok (= 1 (cffi:mem-ref result :uint8)))
               (ok (equal '(0.5d0 1.5d0 2.5d0 3.5d0)
                          (loop for index below 4 collect (cffi:mem-ref result :double (+ 8 (* 8 index))))))))
           (testing "a struct of 4 bytes: an integer"
             (ffi-call "accesskit_node_set_color_value" node #x04030201)
             (cffi:with-foreign-object (result :uint8 5)
               (ffi-call "accesskit_node_color_value" result node)
               (ok (equal '(1 1 2 3 4) (loop for index below 5 collect (cffi:mem-aref result :uint8 index)))
                   "red is the low byte; a result of 5 bytes is not a register's")))
           (testing "a result of 8 or 2 bytes: an integer"
             (ffi-call "accesskit_node_set_font_size" node 1.5f0)
             (let ((bits (ffi-call "accesskit_node_font_size" node)))
               (ok (= 1 (ldb (byte 8 0) bits)))
               (ok (= #x3FC00000 (ldb (byte 32 32) bits)) "1.5 as a single float"))
             (ffi-call "accesskit_node_set_expanded" node t)
             (ok (= #x0101 (ffi-call "accesskit_node_is_expanded" node)))
             (ffi-call "accesskit_node_set_expanded" node nil)
             (ok (= #x0001 (ffi-call "accesskit_node_is_expanded" node)))))
      (ffi-call "accesskit_node_free" node))))

;;; --- the generator ---

(defun generated-text (&rest arguments)
  (with-output-to-string (out) (apply #'gen:generate-bindings :stream out arguments)))

(deftest committed-bindings-are-what-the-generator-writes
  (ok (equal (remove #\Return (uiop:read-file-string (gen:bindings-file) :external-format :utf-8))
             (generated-text))
      "src/bindings.lisp was written by (write-bindings-file) and not touched since")
  (ok (equal '("accesskit.h") (gen:bound-headers)))
  (ok (uiop:file-exists-p (merge-pathnames "accesskit.h" (gen:include-directory)))))

(defparameter *probe-header*
  '("#ifndef PROBE_H"
    "#define PROBE_H"
    "#include <stdint.h>"
    "/** accesskit_probe_in_block_comment(void); */"
    "enum accesskit_probe_kind"
    "#ifdef __cplusplus"
    "    : uint8_t"
    "#endif  // __cplusplus"
    "{"
    "  /** One. */"
    "  ACCESSKIT_PROBE_KIND_FIRST_ONE,"
    "  ACCESSKIT_PROBE_KIND_SECOND,"
    "};"
    "#ifndef __cplusplus"
    "typedef uint8_t accesskit_probe_kind;"
    "#endif  // __cplusplus"
    "typedef struct accesskit_probe accesskit_probe;"
    "typedef uint64_t accesskit_probe_id;"
    "typedef struct accesskit_probe_small {"
    "  uint8_t first;"
    "  uint8_t second[3];"
    "} accesskit_probe_small;"
    "typedef struct accesskit_probe_large {"
    "  bool has_value;"
    "  double value;"
    "  accesskit_probe_small small;"
    "} accesskit_probe_large;"
    "typedef void (*accesskit_probe_callback)(struct accesskit_probe *probe, void *userdata);"
    "#ifdef __cplusplus"
    "extern \"C\" {"
    "#endif  // __cplusplus"
    "struct accesskit_probe *accesskit_probe_new(accesskit_probe_kind kind, accesskit_probe_id id);"
    "bool accesskit_probe_plain(const struct accesskit_probe *probe, const char *name, size_t length,"
    "                           accesskit_probe_callback callback, void *userdata, double x, float y, int32_t z);"
    "char *accesskit_probe_text(const struct accesskit_probe *probe);"
    "void accesskit_probe_take_small(struct accesskit_probe *probe, struct accesskit_probe_small value);"
    "void accesskit_probe_take_large(struct accesskit_probe *probe, struct accesskit_probe_large value);"
    "struct accesskit_probe_small accesskit_probe_small_of(const struct accesskit_probe *probe);"
    "struct accesskit_probe_large accesskit_probe_large_of(const struct accesskit_probe *probe);"
    "#if defined(__ANDROID__)"
    "void accesskit_probe_android(JNIEnv *env);"
    "#endif"
    "#if defined(ACCESSKIT_MACOS)"
    "void accesskit_probe_macos(void *view);"
    "#endif"
    "#if (defined(__linux__) || defined(__DragonFly__) || defined(__FreeBSD__) || \\"
    "     defined(__NetBSD__) || defined(__OpenBSD__))"
    "void accesskit_probe_unix(struct accesskit_probe *probe, struct accesskit_probe_large value);"
    "#endif"
    "#if defined(_WIN32)"
    "LRESULT accesskit_probe_windows(HWND hwnd, WPARAM wparam, LPARAM lparam);"
    "#endif"
    "#ifdef __cplusplus"
    "}  // extern \"C\""
    "#endif  // __cplusplus"
    "#endif  /* PROBE_H */")
  "A header the generator has never seen: its rules decide, not a list of names.")

(defun probe-text (&rest more)
  "What the generator writes for *PROBE-HEADER* with the lines MORE before its end."
  (call-with-empty-directory
   (lambda (directory)
     (with-open-file (out (merge-pathnames "probe.h" directory) :direction :output :external-format :utf-8)
       (format out "~{~A~%~}" (append (butlast *probe-header*) more (last *probe-header*))))
     (generated-text :include-directory directory :headers '("probe.h") :version "9.8.7"))))

(defun plain (form)
  "FORM with every symbol a keyword, so that packages do not matter."
  (cond ((consp form) (cons (plain (car form)) (plain (cdr form))))
        ((and form (symbolp form)) (intern (symbol-name form) :keyword))
        (t form)))

(defun read-generated (text features)
  "The forms of TEXT as a Lisp with FEATURES reads them, symbols as keywords."
  (let ((package (make-package "CL-STACK-ACCESSKIT/TESTS/GENERATED" :use '())))
    (unwind-protect
         (with-standard-io-syntax
           (let ((*package* package) (*features* features) (*read-eval* nil))
             (with-input-from-string (in text)
               (loop for form = (read in nil in)
                     until (eq form in) collect (plain form)))))
      (delete-package package))))

(defun generated-function (name forms)
  (find-if (lambda (form) (and (eq :defcfun (first form)) (equal name (first (second form))))) forms))

(deftest generator-follows-its-rules-on-a-header-it-has-not-seen
  (let* ((text (probe-text))
         (windows (read-generated text '(:windows :x86-64)))
         (linux (read-generated text '(:unix :linux :x86-64)))
         (macos (read-generated text '(:unix :darwin :arm64))))
    (testing "types"
      (ok (equal '(:defcfun ("accesskit_probe_plain" :accesskit-probe-plain) (:boolean :uint8)
                   (:probe :pointer) (:name :string) (:length :size) (:callback :pointer) (:userdata :pointer)
                   (:x :double) (:y :float) (:z :int32))
                 (generated-function "accesskit_probe_plain" windows)))
      (ok (equal '(:defcfun ("accesskit_probe_new" :accesskit-probe-new) :pointer (:kind :uint8) (:id :uint64))
                 (generated-function "accesskit_probe_new" windows)))
      (ok (eq :pointer (third (generated-function "accesskit_probe_text" windows)))
          "a char * result stays a pointer: it has to be freed"))
    (testing "structs by value"
      (ok (equal '(:void (:probe :pointer) (:value :uint32))
                 (cddr (generated-function "accesskit_probe_take_small" windows))))
      (ok (equal '(:void (:probe :pointer) (:value :pointer))
                 (cddr (generated-function "accesskit_probe_take_large" windows))))
      (ok (equal '(:uint32 (:probe :pointer)) (cddr (generated-function "accesskit_probe_small_of" windows))))
      (ok (equal '(:pointer (:result :pointer) (:probe :pointer))
                 (cddr (generated-function "accesskit_probe_large_of" windows))))
      (ok (notany (lambda (name) (generated-function name linux))
                  '("accesskit_probe_take_small" "accesskit_probe_take_large" "accesskit_probe_small_of"
                    "accesskit_probe_large_of" "accesskit_probe_unix"))
          "only where the rule was checked: Windows on x86-64"))
    (testing "platforms"
      (ok (equal '(:int64 (:hwnd :pointer) (:wparam :uint64) (:lparam :int64))
                 (cddr (generated-function "accesskit_probe_windows" windows))))
      (ok (null (generated-function "accesskit_probe_windows" linux)))
      (ok (generated-function "accesskit_probe_macos" macos))
      (ok (null (generated-function "accesskit_probe_macos" linux)))
      (ok (null (generated-function "accesskit_probe_macos" windows)))
      (ok (not (search "accesskit_probe_android" text)) "Android is skipped")
      (ok (not (search "accesskit_probe_in_block_comment" text)) "and so are comments"))
    (testing "constants, structs, version"
      (ok (member '(:defconstant :+accesskit-probe-kind-first-one+ 0) windows :test #'equal))
      (ok (member '(:defconstant :+accesskit-probe-kind-second+ 1) windows :test #'equal))
      (ok (member '(:defcstruct :accesskit-probe-small (:first :uint8 :offset 0) (:second :uint8 :count 3 :offset 1))
                  windows :test #'equal))
      (ok (member '(:defcstruct :accesskit-probe-large (:has-value (:boolean :uint8) :offset 0)
                    (:value :double :offset 8) (:small (:struct :accesskit-probe-small) :offset 16))
                  windows :test #'equal))
      (ok (member '(:defun :accesskit-header-version nil "9.8.7") windows :test #'equal)))))

(deftest generator-refuses-what-it-does-not-know
  (flet ((refused-p (&rest lines)
           (typep (condition-from (apply #'probe-text lines)) 'error)))
    (ok (not (refused-p)) "the probe header itself is accepted")
    (ok (not (refused-p "void accesskit_probe_more(float value);")) "and with one more prototype of known types")
    (ok (refused-p "void accesskit_probe_unknown(accesskit_mystery value);") "an unknown parameter type")
    (ok (refused-p "accesskit_mystery accesskit_probe_unknown(float value);") "an unknown result type")
    (ok (refused-p "void accesskit_probe_plain(float value);") "two prototypes of one name")
    (ok (refused-p "#if defined(__HAIKU__)" "void accesskit_probe_haiku(float value);" "#endif")
        "a condition it does not know")
    (ok (refused-p "typedef struct accesskit_probe_bits {" "  unsigned flags : 3;" "} accesskit_probe_bits;")
        "a struct member it cannot lay out")))
