(in-package #:cl-stack-accesskit/tests)

;;; The adapter on a window of cl-stack-sdl3, as the backend that draws with Impeller has
;;; it. On macOS SDL makes the process an application with an icon in the Dock, so these
;;; cases run only where CL_STACK_UI_MAY_SHOW is 1.

(defun may-show-p ()
  (equal "1" (uiop:getenv "CL_STACK_UI_MAY_SHOW")))

(defun call-with-sdl-window (function)
  "Call FUNCTION with a shown SDL window of 400 by 300 and what the system calls it."
  (cl-stack-sdl3:with-sdl3-float-traps
    (cl-stack-sdl3:open-sdl3)
    (unwind-protect
         (let ((window (cl-stack-sdl3.ffi:sdl-create-window "cl-stack-accesskit test" 400 300 0)))
           (unwind-protect
                (progn
                  (settle)
                  (funcall function window (cl-stack-sdl3:window-native-handle window)))
             (cl-stack-sdl3.ffi:sdl-destroy-window window)))
      (cl-stack-sdl3:close-sdl3))))

(defun settle ()
  "Read SDL's events until there is none for a fifth of a second."
  (loop repeat 200
        while (cl-stack-sdl3:wait-event 200)))

(defun window-number (handle)
  "The WINDOW that MAKE-ACCESSKIT-ADAPTER takes, from the plist HANDLE."
  (let ((window (getf handle :window)))
    (if (cffi:pointerp window) (cffi:pointer-address window) window)))

(deftest an-sdl-window-has-an-adapter
  (if (may-show-p)
      (call-with-sdl-window
       (lambda (sdl-window handle)
         (declare (ignorable sdl-window))
         (ok (member (getf handle :kind) '(:cocoa :x11 :wayland)) (princ-to-string (getf handle :kind)))
         (let ((window (window-number handle)))
           (ak:with-accesskit-adapter (adapter window :tree #'form-tree :action #'list)
             (ok (plusp (wake window adapter)))
             (ok (eq t (ak:update-accesskit-window-focus adapter t)))
             #+darwin
             (progn
               (ok (equal "save" (focused-id window)) "SDL's window answers for the focused element")
               (update adapter :focus 5)
               (settle)
               (ok (equal "volume" (focused-id window))))
             #-darwin
             (progn
               (ok (state-p "focused" (element "save")))
               (when (eq :x11 (getf handle :kind))
                 (cffi:with-foreign-objects ((x :int) (y :int))
                   (cl-stack-sdl3.ffi:sdl-get-window-position sdl-window x y)
                   (let* ((x (cffi:mem-ref x :int))
                          (y (cffi:mem-ref y :int))
                          (place (list x y (+ x 400) (+ y 300))))
                     (ak:update-accesskit-window-bounds adapter place place)
                     (ok (equal (list (+ x 10) (+ y 20) 100 30) (getf (element "save") :box))
                         "the place on the screen")))))
             (settle)
             (ok (eq t (ak:update-accesskit-adapter adapter #'form-tree)) "after SDL's events")))))
      (skip "CL_STACK_UI_MAY_SHOW is not 1")))
