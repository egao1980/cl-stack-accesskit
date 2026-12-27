(in-package #:cl-stack-accesskit)

;;; The native library. The ASDF component (:native-library "accesskit" ...) of the
;;; system loads it from $CL_STACK_ACCESSKIT_NATIVE, native/ or lib/<pair>/. That
;;; component is optional and says nothing about a missing file. On Windows the last
;;; form of this file signals ACCESSKIT-LIBRARY-NOT-FOUND for it, with the same search
;;; LOAD-ACCESSKIT-LIBRARY runs. Elsewhere the package loads without the library, and
;;; MAKE-ACCESSKIT-ADAPTER says :LIBRARY-MISSING. The library is always opened by an
;;; absolute path, never through the system search path.

(defvar *loaded-library* nil
  "The library file LOAD-ACCESSKIT-LIBRARY loaded, when the ASDF component loaded none.")

(defun accesskit-platform ()
  "The overlay pair of this image, such as \"windows-amd64\"."
  (asdf-native:host-pair))

(defun accesskit-overlay ()
  "The overlay directory of this platform, relative to the system: \"lib/<pair>/\"."
  (format nil "lib/~A/" (accesskit-platform)))

(defparameter *library-platforms* '("windows-amd64" "darwin-arm64" "linux-amd64")
  "The overlay pairs that AccessKit has a library for. On the others MAKE-ACCESSKIT-ADAPTER
says :UNSUPPORTED-PLATFORM.")

(defun accesskit-library-path ()
  "The truename of the AccessKit library file that is loaded, or NIL."
  (or (asdf-native:library-loaded-path "cl-stack-accesskit" "accesskit")
      *loaded-library*))

(defun library-problem ()
  "Why no adapter can be made without a look at the window, a reason of
ACCESSKIT-ADAPTER-ERROR, or NIL."
  (cond ((not (member (accesskit-platform) *library-platforms* :test #'equal)) :unsupported-platform)
        ((null (accesskit-library-path)) :library-missing)))

(defun search-directories (directory)
  "DIRECTORY alone when given, else the three places of the contract in order."
  (if directory
      (list (uiop:ensure-directory-pathname directory))
      (let ((root (asdf:system-source-directory "cl-stack-accesskit"))
            (override (uiop:getenvp "CL_STACK_ACCESSKIT_NATIVE")))
        (append (and override (list (uiop:ensure-directory-pathname override)))
                (list (merge-pathnames "native/" root)
                      (merge-pathnames (accesskit-overlay) root))))))

(defun find-accesskit-library (directory)
  "The first library file that exists, or NIL; and every pathname looked for."
  (let ((tried (loop for place in (search-directories directory)
                     append (loop for name in (asdf-native:file-name-variants "accesskit")
                                  collect (merge-pathnames name place)))))
    (values (find-if #'uiop:file-exists-p tried) tried)))

(defun same-file-p (path other)
  "True when the truenames PATH and OTHER name one file. Windows file names are
case-insensitive, and TRUENAME there keeps the case it was given."
  (or (uiop:pathname-equal path other)
      (and (uiop:os-windows-p)
           (string-equal (uiop:native-namestring path) (uiop:native-namestring other)))))

(defun open-library (file)
  "Make FILE the loaded AccessKit library and return the loaded pathname. The file
that is loaded is not opened again. A file the linker refuses is CFFI's
LOAD-FOREIGN-LIBRARY-ERROR, with the linker's message."
  (let ((path (truename file))
        (loaded (accesskit-library-path)))
    (cond ((null loaded)
           (with-accesskit-float-traps (cffi:load-foreign-library path))
           (setf *loaded-library* path))
          ((same-file-p path (truename loaded))
           loaded)
          (t
           (error 'accesskit-library-already-loaded :loaded loaded :requested path)))))

(defun load-accesskit-library (&key directory)
  "Load the AccessKit library and return its truename. With no DIRECTORY the search
is $CL_STACK_ACCESSKIT_NATIVE, native/, lib/<pair>/ of the system; with one, only
there. No file: ACCESSKIT-LIBRARY-NOT-FOUND, with the restarts USE-VALUE (a library
file to load), RETRY (search again) and CONTINUE (return NIL). A file given to
USE-VALUE that does not exist signals it again, with the same restarts. A file
other than the loaded one: ACCESSKIT-LIBRARY-ALREADY-LOADED."
  (let ((named nil))
    (loop
      (multiple-value-bind (found tried)
          (if named
              (values (and (uiop:file-exists-p named) named) (list named))
              (find-accesskit-library directory))
        (when found
          (return (open-library found)))
        (restart-case
            (error 'accesskit-library-not-found :platform (accesskit-platform)
                                                :overlay (accesskit-overlay)
                                                :tried tried)
          (use-value (file)
            :report "Load a library file you name."
            :interactive (lambda ()
                           (format *query-io* "~&AccessKit library file: ")
                           (finish-output *query-io*)
                           (list (pathname (read-line *query-io*))))
            (setf named (merge-pathnames file)))
          (retry ()
            :report "Search for the AccessKit library again."
            (setf named nil))
          (continue ()
            :report "Go on without the AccessKit library."
            (return nil)))))))

;; At ASDF load, when the component loaded no library: one that is there but could not
;; be loaded is an error everywhere, one that is not there only on Windows.
(when (and (eq :library-missing (library-problem))
           (or (equal "windows-amd64" (accesskit-platform))
               (find-accesskit-library nil)))
  (load-accesskit-library))
