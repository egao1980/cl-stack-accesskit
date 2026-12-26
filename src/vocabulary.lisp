(in-package #:cl-stack-accesskit)

;;; The words of a tree. Roles, actions and the words of enum properties come from
;;; the constants of CL-STACK-ACCESSKIT.FFI, not from a second list.

(defun accesskit-roles ()
  "The roles of a node as keywords, in the order of the header. A fresh list."
  (error "Not implemented: accesskit-roles"))

(defun accesskit-actions ()
  "The actions of a node and of a request as keywords, in the order of the header.
A fresh list."
  (error "Not implemented: accesskit-actions"))

(defun accesskit-properties ()
  "The properties of a node: a fresh alist of keyword and type. A type is :FLAG,
:BOOLEAN, :STRING, :ID, :IDS, :DOUBLE, :FLOAT, :INDEX, :COLOR, :DECORATION,
:RECT, :AFFINE, :SELECTION, :OCTETS, :FLOATS, :ACTIONS, :CUSTOM-ACTIONS or
(MEMBER word...)."
  (error "Not implemented: accesskit-properties"))
