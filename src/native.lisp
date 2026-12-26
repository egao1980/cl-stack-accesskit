(in-package #:cl-stack-accesskit)

;;; Checked Lisp data to a native accesskit_tree_update, a native request to Lisp
;;; data, and the counts of what is alive.

(defun accesskit-live-counts ()
  "How many native objects this layer owns now: a fresh plist (:ADAPTERS n :NODES n
:UPDATES n :REQUESTS n). All but :ADAPTERS are 0 while none of its functions runs."
  (error "Not implemented: accesskit-live-counts"))

(defun accesskit-tree-debug (tree)
  "Check TREE as an adapter would, make its native update, and return the text
AccessKit writes for it (accesskit_tree_update_debug). For tests and for looking.
The text holds everything the tree holds, values of fields included."
  (declare (ignore tree))
  (error "Not implemented: accesskit-tree-debug"))

(defun read-action-request (request)
  "The plist of the native accesskit_action_request at the pointer REQUEST:
(:ACTION action :NODE id) and, when it has data, the kind of the data and its
value. REQUEST stays the caller's and is not freed."
  (declare (ignore request))
  (error "Not implemented: read-action-request"))
