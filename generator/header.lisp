(in-package #:cl-stack-accesskit.generator)

;;; Reading a header into declarations. Continued lines are joined, comments go,
;;; and each line is cut into tokens. The lines of the preprocessor say for which
;;; platform the lines after them are. What is left is cut into statements at each ;
;;; outside braces. Anything that is not one of the forms known here is an error:
;;; nothing is guessed and nothing is left out silently.
;;;
;;; Types are only spelled out here (C-TYPE). What they mean is resolve.lisp's.

(defstruct (c-type (:constructor make-c-type (base stars const-p)))
  "A C type as the header spells it, without the word struct: its name, the number
of stars, and whether what it names (or the first star points to) is const."
  base stars const-p)

(defstruct declarator
  "A parameter, a struct member or a result: its C name (NIL for a result), its
type, and the length of an array or NIL."
  name type count)

(defstruct aggregate
  "What a struct or a union holds. KIND is :STRUCT or :UNION. MEMBERS are
declarators, and aggregates for the members without a name of their own."
  kind members)

(defstruct c-declaration
  "What one statement declares. PLATFORM is :COMMON, :WINDOWS, :MACOS or :UNIX."
  name platform)

(defstruct (opaque (:include c-declaration)) "A struct whose members the header does not give.")

(defstruct (alias (:include c-declaration)) "Another name for TYPE." type)

(defstruct (enumeration (:include c-declaration)) "MEMBERS are C names; they count from 0." members)

(defstruct (struct (:include c-declaration)) aggregate)

(defstruct (prototype (:include c-declaration)) result parameters)

(defstruct (foreign-variable (:include c-declaration)))

;;; --- text to tokens ---

(defun word-char-p (char)
  (or (alphanumericp char) (char= char #\_)))

(defun word-p (token)
  (and token (word-char-p (char token 0)) (not (digit-char-p (char token 0)))))

(defun join-continued-lines (text)
  "TEXT without carriage returns and without each backslash at a line's end and that
line end. As in C, this comes before comments are looked for."
  (let ((text (remove #\Return text)))
    (with-output-to-string (out)
      (loop with start = 0
            for backslash = (search '(#\\ #\Newline) text :start2 start)
            do (write-string text out :start start :end backslash)
            while backslash
            do (setf start (+ backslash 2))))))

(defun strip-comments (text)
  "TEXT without C comments: a block comment leaves a line end. The headers have no
literal that could hold the start of one."
  (with-output-to-string (out)
    (loop with start = 0
          for slash = (loop for at = (position #\/ text :start start) then (position #\/ text :start (1+ at))
                            while at
                            when (and (< (1+ at) (length text)) (find (char text (1+ at)) "/*"))
                              return at)
          do (write-string text out :start start :end slash)
          while slash
          do (if (char= #\/ (char text (1+ slash)))
                 (setf start (or (position #\Newline text :start slash) (length text)))
                 (let ((close (search "*/" text :start2 (+ slash 2))))
                   (terpri out)
                   (setf start (if close (+ close 2) (length text))))))))

(defun tokenize (line)
  "The C tokens of LINE as strings: words and numbers, and every other character alone."
  (let ((tokens '()) (index 0) (end (length line)))
    (loop while (< index end)
          do (let* ((char (char line index))
                    (stop (if (word-char-p char)
                              (or (position-if-not #'word-char-p line :start index) end)
                              (1+ index))))
               (unless (member char '(#\Space #\Tab))
                 (push (subseq line index stop) tokens))
               (setf index stop)))
    (nreverse tokens)))

(defun has-token-p (string tokens)
  (member string tokens :test #'equal))

(defun split-tokens (tokens separator)
  "TOKENS cut at each SEPARATOR that is not inside parentheses or braces. An
empty part after the last separator is no part."
  (let ((parts '()) (part '()) (depth 0))
    (dolist (token tokens)
      (cond ((and (zerop depth) (string= token separator))
             (push (nreverse part) parts)
             (setf part '()))
            (t (cond ((has-token-p token '("(" "{")) (incf depth))
                     ((has-token-p token '(")" "}")) (decf depth)))
               (push token part))))
    (when part
      (push (nreverse part) parts))
    (nreverse parts)))

(defun refuse (tokens what)
  "The header holds something the generator does not know."
  (error "The generator does not know this ~A: ~{~A~^ ~}" what tokens))

;;; --- conditions ---

(defparameter *conditions*
  '((:windows "_WIN32")
    (:macos "ACCESSKIT_MACOS")
    (:unix "__linux__" "__DragonFly__" "__FreeBSD__" "__NetBSD__" "__OpenBSD__")
    (:skipped "__cplusplus")
    (:skipped "__ANDROID__")
    ;; Sets ACCESSKIT_MACOS and its like from Apple's own header; declares nothing.
    (:skipped "__APPLE__")
    (:skipped "ACCESSKIT_IOS" "ACCESSKIT_TVOS" "ACCESSKIT_VISIONOS" "ACCESSKIT_WATCHOS"))
  "The platform of the lines under an #if that any one of the macros is defined.")

(defun defined-macros (tokens)
  "The macros of which one has to be defined for the lines under the directive
TOKENS (without its #), or NIL when it asks for anything else."
  (destructuring-bind (directive &rest condition) tokens
    (let ((macros (remove "defined" (remove-if-not #'word-p condition) :test #'string=)))
      (when (or (and (string= "ifdef" directive) (null (rest condition)))
                (and (string= "if" directive)
                     (= (length macros) (count "defined" condition :test #'string=))
                     (every (lambda (token) (or (word-p token) (has-token-p token '("(" ")" "|"))))
                            condition)))
        macros))))

(defun condition-platform (tokens)
  "The platform of the lines under the #if, #ifdef or #ifndef TOKENS: :COMMON for
an include guard and for what is not C++, :SKIPPED for what is not read."
  (destructuring-bind (directive &optional macro &rest more) tokens
    (if (and (string= "ifndef" directive) macro (null more)
             (or (string= "__cplusplus" macro) (uiop:string-suffix-p macro "_H")))
        :common
        (let ((macros (defined-macros tokens)))
          (or (first (find-if (lambda (known) (null (set-exclusive-or macros (rest known) :test #'string=)))
                              *conditions*))
              (refuse tokens "condition"))))))

(defun nested-platform (outer tokens)
  "The platform of the lines under the condition TOKENS inside OUTER."
  (if (eq :skipped outer)
      :skipped
      (let ((inner (condition-platform tokens)))
        (cond ((eq :common inner) outer)
              ((member outer (list :common inner)) inner)
              ((eq :skipped inner) inner)
              (t (refuse tokens "condition inside another"))))))

(defun follow-directive (tokens platforms)
  "PLATFORMS after the directive TOKENS. The first of them is that of the lines that
follow; the others are those around it."
  (let ((directive (first tokens)))
    (cond ((has-token-p directive '("if" "ifdef" "ifndef"))
           (cons (nested-platform (first platforms) tokens) platforms))
          ((and (equal "endif" directive) (rest platforms))
           (rest platforms))
          ((eq :skipped (first platforms))
           (if (and (has-token-p directive '("else" "elif")) (not (eq :skipped (second platforms))))
               (refuse tokens "directive")
               platforms))
          ((or (equal "include" directive)
               (and (equal "define" directive) (null (cddr tokens))))
           platforms)
          (t (refuse tokens "directive")))))

(defun read-sections (text)
  "The tokens of TEXT that are not skipped, cut where the platform changes: a list
of (platform . tokens)."
  (let ((platforms '(:common)) (sections '()))
    (with-input-from-string (in text)
      (loop for line = (read-line in nil)
            while line
            do (let ((tokens (tokenize line)) (platform (first platforms)))
                 (cond ((equal "#" (first tokens))
                        (setf platforms (follow-directive (rest tokens) platforms)))
                       ((or (null tokens) (eq :skipped platform)))
                       ((eq platform (first (first sections)))
                        (setf (rest (first sections)) (revappend tokens (rest (first sections)))))
                       (t (push (cons platform (reverse tokens)) sections))))))
    (when (rest platforms)
      (error "The header ends inside a condition."))
    (loop for (platform . tokens) in (nreverse sections)
          collect (cons platform (nreverse tokens)))))

;;; --- statements ---

(defun array-count (bracket all)
  "The length in the tokens BRACKET, [ number ], or NIL when there are none."
  (when bracket
    (or (and (= 3 (length bracket))
             (string= "]" (third bracket))
             (every #'digit-char-p (second bracket))
             (parse-integer (second bracket)))
        (refuse all "array"))))

(defun read-declarator (tokens &key (named t))
  "The DECLARATOR that TOKENS spell: one with a name, or when NAMED is NIL a result."
  (let* ((bracket (has-token-p "[" tokens))
         (spelled (ldiff tokens bracket))
         (words (remove-if (lambda (token) (has-token-p token '("const" "struct"))) spelled))
         (name (when named (first (last words))))
         (type (if named (butlast words) words))
         (stars (rest type)))
    (unless (and (word-p (first type))
                 (or (not named) (word-p name))
                 (every (lambda (token) (string= "*" token)) stars))
      (refuse tokens "declaration"))
    (make-declarator
     :name name
     :count (array-count bracket tokens)
     :type (make-c-type (first type) (length stars)
                        (and (has-token-p "const" (ldiff spelled (has-token-p "*" spelled))) t)))))

(defun read-prototype (tokens)
  (let* ((open (has-token-p "(" tokens))
         (before (ldiff tokens open))
         (inside (butlast (rest open)))
         (name (first (last before))))
    (unless (and (word-p name) (rest before) (equal ")" (first (last open))))
      (refuse tokens "statement"))
    (make-prototype :name name
                    :result (declarator-type (read-declarator (butlast before) :named nil))
                    :parameters (unless (equal '("void") inside)
                                  (mapcar #'read-declarator (split-tokens inside ","))))))

(defun read-enumeration (name inside)
  "The enum NAME, whose members are the tokens INSIDE its braces."
  (make-enumeration
   :name name
   :members (loop for member in (split-tokens inside ",")
                  collect (if (and (word-p (first member)) (null (rest member)))
                              (first member)
                              (refuse member "enum member")))))

(defun read-aggregate (tokens)
  "The AGGREGATE of TOKENS: struct { members } or union { members }."
  (destructuring-bind (kind open &rest inside) tokens
    (unless (and (has-token-p kind '("struct" "union"))
                 (string= "{" open)
                 (equal "}" (first (last inside)))
                 (rest inside))
      (refuse tokens "struct"))
    (make-aggregate :kind (if (string= "union" kind) :union :struct)
                    :members (loop for member in (split-tokens (butlast inside) ";")
                                   collect (if (has-token-p "{" member)
                                               (read-aggregate member)
                                               (read-declarator member))))))

(defun read-braced-typedef (tokens)
  "What typedef TOKENS declare: an enum or a struct with its members and its name
before and after them."
  (destructuring-bind (kind name &rest braces) (butlast tokens)
    (unless (and (equal name (first (last tokens))) (equal "{" (first braces)) (equal "}" (first (last braces))))
      (refuse tokens "typedef"))
    (if (string= "enum" kind)
        (list (read-enumeration name (butlast (rest braces)))
              (make-alias :name name :type (make-c-type "int" 0 nil)))
        (list (make-struct :name name :aggregate (read-aggregate (cons kind braces)))))))

(defun read-callback-typedef (tokens)
  "What typedef TOKENS declare: a pointer to a function, result (*name)(parameters)."
  (destructuring-bind (&optional star name close next &rest more) (rest (has-token-p "(" tokens))
    (declare (ignore more))
    (unless (and (equal "*" star) (word-p name) (equal ")" close) (equal "(" next))
      (refuse tokens "typedef"))
    (list (make-alias :name name :type (make-c-type "void" 1 nil)))))

(defun read-typedef (tokens)
  "The declarations of TOKENS, what follows typedef."
  (cond ((has-token-p "{" tokens) (read-braced-typedef tokens))
        ((has-token-p "(" tokens) (read-callback-typedef tokens))
        ((and (string= "struct" (first tokens)) (= 3 (length tokens)) (equal (second tokens) (third tokens)))
         (list (make-opaque :name (second tokens))))
        (t (let ((declarator (read-declarator tokens)))
             (when (declarator-count declarator)
               (refuse tokens "typedef"))
             (list (make-alias :name (declarator-name declarator) :type (declarator-type declarator)))))))

(defun read-statement (tokens)
  "The declarations of the statement TOKENS, known by its first word."
  (let ((word (first tokens)))
    (cond ((equal "typedef" word) (read-typedef (rest tokens)))
          ((and (equal "enum" word) (equal "{" (third tokens)) (equal "}" (first (last tokens))))
           (list (read-enumeration (second tokens) (butlast (cdddr tokens)))))
          ((equal "extern" word)
           (list (make-foreign-variable :name (declarator-name (read-declarator (rest tokens))))))
          (t (list (read-prototype tokens))))))

(defun read-header (text)
  "The declarations of the header TEXT, in header order."
  (loop for (platform . tokens) in (read-sections (strip-comments (join-continued-lines text)))
        append (loop for statement in (split-tokens tokens ";")
                     append (loop for c-declaration in (read-statement statement)
                                  do (setf (c-declaration-platform c-declaration) platform)
                                  collect c-declaration))))

(defun read-headers (directory names)
  "The declarations of the header files NAMES of DIRECTORY."
  (loop for name in names
        append (read-header (uiop:read-file-string (merge-pathnames name directory)
                                                   :external-format :utf-8))))
