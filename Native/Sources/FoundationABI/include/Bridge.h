#ifndef MATROSKA_SWIFT_ABI
#define MATROSKA_SWIFT_ABI
#include <corec/node/node.h>
#include <corec/helpers/parser/parser.h>
#include <corec/str/str.h>
#include <matroska2/matroska.h>
#include <matroska2/matroska_classes.h>
#include <corec/memheap.h>

// Fixed-signature accessors for the public Core-C virtual tables and C macros.
void ms_init_node(node *, nodecontext *, fourcc_t);
void ms_done_node(node *);
nodecontext *ms_context(const void *);
fourcc_t ms_class(const void *);
size_t ms_class_size(fourcc_t);
void ms_init_semantics(void);
#endif
