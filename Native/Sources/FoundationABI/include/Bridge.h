#ifndef MATROSKA_SWIFT_ABI
#define MATROSKA_SWIFT_ABI
#include <corec/node/node.h>
#include <corec/node/node_internal.h>
#include <corec/helpers/parser/parser.h>
#include <corec/str/str.h>
#include <matroska2/matroska.h>
#include <matroska2/matroska_classes.h>
#include <corec/memheap.h>
#include <corec/helpers/file/file.h>
#include <corec/helpers/file/streams.h>
#include <corec/helpers/date/date.h>

// Fixed-signature accessors for the public Core-C virtual tables and C macros.
void ms_init_node(node *, nodecontext *, fourcc_t);
void ms_done_node(node *);
nodecontext *ms_context(const void *);
fourcc_t ms_class(const void *);
size_t ms_class_size(fourcc_t);
fourcc_t ms_context_class(void);
bool_t ms_is_part(fourcc_t id, fourcc_t base);
void ms_init_semantics(void);
typedef struct { fourcc_t id, parent; } ms_builtin;
const ms_builtin *ms_builtins(size_t *count);
size_t ms_vmt_size(fourcc_t);
void ms_node_header(node *, const void *, fourcc_t);
enum { MS_VMT_OFFSET = offsetof(nodeclass_with_vmt, VMT), MS_NODE = NODE_CLASS, MS_TREE = NODETREE_CLASS,
       MS_CONTEXT = NODECONTEXT_CLASS, MS_MODULE = NODEMODULE_CLASS,
       MS_STDOUT = STDOUT_ID, MS_STDIN = STDIN_ID, MS_STDERR = STDERR_ID, MS_MAX_DATA = MAXDATA, MS_FILE = FILE_CLASS, MS_MEMORY = MEMSTREAM_CLASS, MS_STREAM = STREAM_CLASS,
       MS_MASTER = EBML_MASTER_CLASS, MS_ELEMENT = EBML_ELEMENT_CLASS,
       MS_UNSIGNED = EBML_INTEGER_CLASS, MS_SIGNED = EBML_SINTEGER_CLASS,
       MS_BINARY = EBML_BINARY_CLASS, MS_FLOAT = EBML_FLOAT_CLASS, MS_STRING = EBML_STRING_CLASS, MS_DATE = EBML_DATE_CLASS };
typedef struct { MEMHEAD_POINTER_HOLDER; } ms_array_header;
enum { MS_ARRAY_PREFIX = offsetof(ms_array_header, data), MS_HEAP_PREFIX = offsetof(cc_memheap, data) };
int ms_element_compare(void *, void *);
filepos_t ms_stream_seek(void *, filepos_t, int);
err_t ms_stream_read(void *, void *, size_t, size_t *);
err_t ms_stream_write(void *, const void *, size_t, size_t *);
#endif
