#ifndef PHP_FRAMPP_OPCODE_H
#define PHP_FRAMPP_OPCODE_H

extern zend_module_entry frampp_opcode_module_entry;
#define phpext_frampp_opcode_ptr &frampp_opcode_module_entry

#define PHP_FRAMPP_OPCODE_VERSION "0.1.0"

#if defined(ZTS) && defined(COMPILE_DL_FRAMPP_OPCODE)
ZEND_TSRMLS_CACHE_EXTERN()
#endif

ZEND_BEGIN_MODULE_GLOBALS(frampp_opcode)
    zend_bool enable;
    zend_bool allow_source_fallback;
    char *cache_dir;
    char *artifact_dir;
ZEND_END_MODULE_GLOBALS(frampp_opcode)

ZEND_EXTERN_MODULE_GLOBALS(frampp_opcode)
#define FRAMPP_OPCODE_G(v) ZEND_MODULE_GLOBALS_ACCESSOR(frampp_opcode, v)

#endif
