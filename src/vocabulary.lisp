(in-package #:cl-stack-accesskit)

;;; The words of a tree. Roles, actions and the words of enum properties come from
;;; the constants of CL-STACK-ACCESSKIT.FFI, not from a second list.

(defun enum-words (enum &key except)
  "The members of the C enum with the constants +ACCESSKIT-<ENUM>-...+ as keywords in
header order, so the position of a word is its number. EXCEPT is another enum whose
name begins with ENUM's."
  (flet ((prefix (enum) (format nil "+ACCESSKIT-~A-" enum)))
    (let ((prefix (prefix enum)) (constants '()))
      (do-external-symbols (symbol '#:cl-stack-accesskit.ffi)
        (when (and (uiop:string-prefix-p prefix (symbol-name symbol))
                   (not (and except (uiop:string-prefix-p (prefix except) (symbol-name symbol)))))
          (push symbol constants)))
      (loop for symbol in (sort constants #'< :key #'symbol-value)
            for name = (symbol-name symbol)
            collect (intern (subseq name (length prefix) (1- (length name))) :keyword)))))

(defparameter *roles* (enum-words "ROLE"))

(defparameter *actions* (enum-words "ACTION" :except "ACTION-DATA"))

(defparameter *properties*
  (loop for (type . properties) in
        '((:flag :hidden :multiselectable :required :visited :busy :live-atomic :modal
           :touch-transparent :read-only :disabled :italic :clips-children
           :is-line-breaking-object :is-page-breaking-object :is-spelling-error
           :is-grammar-error :is-search-match :is-suggestion)
          (:boolean :expanded :selected)
          (:string :label :description :value :access-key :author-id :class-name :font-family
           :html-id :html-tag :inner-html :keyboard-shortcut :language :placeholder
           :role-description :state-description :tooltip :url :row-index-text
           :column-index-text :braille-label :braille-role-description)
          (:id :active-descendant :error-message :in-page-link-target :member-of :next-on-line
           :previous-on-line :popup-for)
          (:ids :children :controls :details :described-by :flow-to :labelled-by :owns :radio-group)
          (:double :scroll-x :scroll-x-min :scroll-x-max :scroll-y :scroll-y-min :scroll-y-max
           :numeric-value :min-numeric-value :max-numeric-value :numeric-value-step
           :numeric-value-jump)
          (:float :font-size :font-weight)
          (:index :row-count :column-count :row-index :column-index :row-span :column-span
           :level :size-of-set :position-in-set)
          (:color :color-value :background-color :foreground-color)
          (:decoration :overline :strikethrough :underline)
          (:rect :bounds)
          (:affine :transform)
          (:octets :character-lengths :word-starts)
          (:floats :character-positions :character-widths)
          (:selection :text-selection)
          (:actions :actions :child-actions)
          (:custom-actions :custom-actions)
          ;; The enum of each has the name of the property.
          (:enum :invalid :toggled :live :text-direction :orientation :sort-direction
           :aria-current :auto-complete :has-popup :list-style :text-align :vertical-offset))
        append (loop for property in properties
                     collect (cons property (if (eq :enum type)
                                                (cons 'member (enum-words property))
                                                type))))
  "An alist of property and type, as ACCESSKIT-PROPERTIES gives it.")

(defparameter *property-types*
  (let ((table (make-hash-table :test #'eq)))
    (loop for (property . type) in *properties*
          do (setf (gethash property table) type))
    table)
  "*PROPERTIES* for looking up.")

(defparameter *node-keys* (list* :id :role (mapcar #'car *properties*))
  "The keys a node may have.")

(defparameter *role-type* (cons 'member *roles*))

(defparameter *action-type* (cons 'member *actions*))

(defparameter *decoration-style-type* (cons 'member (enum-words "TEXT-DECORATION-STYLE")))

(defun accesskit-roles ()
  "The roles of a node as keywords, in the order of the header. A fresh list."
  (copy-list *roles*))

(defun accesskit-actions ()
  "The actions of a node and of a request as keywords, in the order of the header.
A fresh list."
  (copy-list *actions*))

(defun accesskit-properties ()
  "The properties of a node: a fresh alist of keyword and type. A type is :FLAG,
:BOOLEAN, :STRING, :ID, :IDS, :DOUBLE, :FLOAT, :INDEX, :COLOR, :DECORATION,
:RECT, :AFFINE, :SELECTION, :OCTETS, :FLOATS, :ACTIONS, :CUSTOM-ACTIONS or
(MEMBER word...). Two that mislead: :POSITION-IN-SET and :LEVEL count from 0, and a node
of the role :LABEL has its words in :VALUE, not in :LABEL."
  (copy-tree *properties*))
