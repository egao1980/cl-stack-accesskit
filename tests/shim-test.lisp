(in-package #:cl-stack-accesskit/tests)

;;; The C functions that stand for those that pass a struct by value on macOS and Unix
;;; (shim/accesskit-shim.c), and their bindings. Slice UI6.

(deftest committed-shim-is-what-the-generator-writes
  (ok (equal (remove #\Return (uiop:read-file-string (gen:shim-file) :external-format :utf-8))
             (with-output-to-string (out) (gen:generate-shim :stream out)))
      "shim/accesskit-shim.c was written by (write-bindings-file) and not touched since"))

(deftest every-function-with-a-struct-by-value-has-a-shim
  (loop for platform in '(:macos :unix)
        for shims = (ffi:accesskit-shims platform)
        for expected = (remove-if-not #'by-value-p (declared-functions :common platform))
        do (ok (equal (sort (mapcar (lambda (name) (concatenate 'string "cl_stack_" name)) expected) #'string<)
                      (sort (mapcar #'car shims) #'string<))
               (format nil "~A: exactly the functions that have no binding of their own" platform))
           (ok (every (lambda (shim)
                        (eq (cdr shim) (ffi-symbol (lisp-name (subseq (car shim) (length "cl_stack_"))))))
                      shims)
               "under the name of the function it stands for"))
  (ok (null (ffi:accesskit-shims :windows))))

#+unix
(deftest every-prototype-of-this-platform-is-in-the-library
  (let* ((platform #+darwin :macos #-darwin :unix)
         (bound (append (ffi:accesskit-bindings platform) (ffi:accesskit-shims platform))))
    (ok (= (length bound) (length (declared-functions :common platform))))
    (ok (null (remove-if (lambda (binding) (fboundp (cdr binding))) bound)) "every one is a function")
    (ok (null (remove-if (lambda (binding) (cffi:foreign-symbol-pointer (car binding))) bound))
        "every one is in the library")))

(deftest a-shim-follows-the-rules-on-a-header-the-generator-has-not-seen
  (let ((text (call-with-empty-directory
               (lambda (directory)
                 (with-open-file (out (merge-pathnames "probe.h" directory) :direction :output)
                   (format out "~{~A~%~}" *probe-header*))
                 (with-output-to-string (out)
                   (gen:generate-shim :stream out :include-directory directory :headers '("probe.h")
                                      :version "9.8.7"))))))
    (flet ((has (&rest lines)
             (search (format nil "~{~A~%~}" lines) text)))
      (ok (has "void cl_stack_accesskit_probe_take_small(accesskit_probe * probe, uint32_t value) {"
               "  accesskit_probe_take_small(probe, ((union { uint32_t bits; accesskit_probe_small value; }){ .bits = value }).value);"
               "}"))
      (ok (has "void cl_stack_accesskit_probe_take_large(accesskit_probe * probe, const accesskit_probe_large *value) {"
               "  accesskit_probe_take_large(probe, *value);"
               "}"))
      (ok (has "uint32_t cl_stack_accesskit_probe_small_of(const accesskit_probe * probe) {"
               "  union { uint32_t bits; accesskit_probe_small value; } result = { .bits = 0 };"
               "  result.value = accesskit_probe_small_of(probe);"
               "  return result.bits;"
               "}"))
      (ok (has "accesskit_probe_large * cl_stack_accesskit_probe_large_of(accesskit_probe_large *result, const accesskit_probe * probe) {"
               "  *result = accesskit_probe_large_of(probe);"
               "  return result;"
               "}"))
      (ok (has "#if !defined(__APPLE__) && !defined(_WIN32)"
               "void cl_stack_accesskit_probe_unix(accesskit_probe * probe, const accesskit_probe_large *value) {"
               "  accesskit_probe_unix(probe, *value);"
               "}"
               "#endif")
          "a function of one platform only there")
      (ok (not (search "cl_stack_accesskit_probe_plain" text)) "none for a function without a struct by value"))))

#+unix
(deftest structs-by-value-cross-through-the-shims
  (let ((node (ffi-call "accesskit_node_new" 0)))
    (unwind-protect
         (progn
           (cffi:with-foreign-objects ((rect :double 4) (result :uint8 40))
             (dotimes (index 4) (setf (cffi:mem-aref rect :double index) (+ index 0.5d0)))
             (ffi-call "accesskit_node_set_bounds" node rect)
             (ok (cffi:pointer-eq result (ffi-call "accesskit_node_bounds" result node)))
             (ok (= 1 (cffi:mem-ref result :uint8)))
             (ok (equal '(0.5d0 1.5d0 2.5d0 3.5d0)
                        (loop for index below 4 collect (cffi:mem-ref result :double (+ 8 (* 8 index)))))))
           (ffi-call "accesskit_node_set_color_value" node #x04030201)
           (cffi:with-foreign-object (result :uint8 5)
             (ffi-call "accesskit_node_color_value" result node)
             (ok (equal '(1 1 2 3 4) (loop for index below 5 collect (cffi:mem-aref result :uint8 index)))
                 "red is the low byte"))
           (ffi-call "accesskit_node_set_font_size" node 1.5f0)
           (let ((bits (ffi-call "accesskit_node_font_size" node)))
             (ok (= 1 (ldb (byte 8 0) bits)))
             (ok (= #x3FC00000 (ldb (byte 32 32) bits)) "1.5 as a single float"))
           (ffi-call "accesskit_node_set_expanded" node t)
           (ok (= #x0101 (ffi-call "accesskit_node_is_expanded" node))))
      (ffi-call "accesskit_node_free" node))))
