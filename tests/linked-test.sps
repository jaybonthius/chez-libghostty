;; The binding calls the libghostty-vt a program is linked with, and a
;; file's only where there is none.
(import (chezscheme) (ghostty) (check))

(define (object-base address)
  (let ([info (make-bytevector 32 0)])
    ((foreign-procedure "dladdr" (uptr u8*) int) address info)
    (bytevector-u64-native-ref info 8)))

(define (in-program? name)
  (= (object-base (foreign-entry name)) (object-base (foreign-entry "(cs)load_shared_object"))))

(test "libghostty-vt is the program's own exactly when it is linked with it"
  (let ([t (make-terminal 10 2)])
    (check-equal? (equal? (getenv "CHEZ_LIBGHOSTTY_LINKED") "required") (in-program? "ghostty_terminal_new"))
    (terminal-close! t)))

(test-exit)
