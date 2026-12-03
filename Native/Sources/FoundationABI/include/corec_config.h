/* Match the reference release ABI regardless of the downstream assertion mode. */
/* #undef CONFIG_DEBUGCHECKS */
/* #undef CONFIG_DEBUG_LEAKS */
#define CONFIG_STDIO

#define CONFIG_UNICODE_BEST

#include "corec/confhelper.h"

#define COREC_PROJECT_VERSION T("1.0.0")
#define COREC_VERSION ((1 << 24) | (0 << 16) | 0)
