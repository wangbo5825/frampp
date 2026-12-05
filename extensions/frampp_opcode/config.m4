PHP_ARG_ENABLE([frampp-opcode],
  [whether to enable FRAMPP encrypted opcode support],
  [AS_HELP_STRING([--enable-frampp-opcode],
    [Enable FRAMPP encrypted opcode loader])],
  [yes])

if test "$PHP_FRAMPP_OPCODE" != "no"; then
  PHP_SETUP_OPENSSL([FRAMPP_OPCODE_SHARED_LIBADD],
    [AC_MSG_ERROR([FRAMPP opcode support requires OpenSSL])])
  PHP_SUBST([FRAMPP_OPCODE_SHARED_LIBADD])
  AC_DEFINE([HAVE_FRAMPP_OPCODE], [1],
    [Define to 1 if FRAMPP encrypted opcode support is enabled])
  PHP_NEW_EXTENSION([frampp_opcode], [frampp_opcode.c], [$ext_shared])
  PHP_ADD_EXTENSION_DEP([frampp_opcode], [opcache])
fi
