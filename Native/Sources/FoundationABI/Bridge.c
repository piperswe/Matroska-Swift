#include "Bridge.h"
#include <stdio.h>
#include <stdlib.h>
#include <pthread.h>
#include <string.h>

extern err_t ms_set_parent(void *, void *, void *);
extern err_t ms_get(void *, dataid, void *, size_t);
extern err_t ms_set(void *, dataid, const void *, size_t);
extern void *ms_set_data(void *, dataid, datatype, const void *);

void ms_init_node(node *n, nodecontext *context, fourcc_t id) {
    nodetree_vmt *vmt = calloc(1, sizeof(*vmt));
    if (!vmt) return;
    vmt->Base.Context = context;
    vmt->Base.ClassId = id;
    vmt->Base.Get = ms_get;
    vmt->Base.Set = ms_set;
    vmt->Base.SetData = ms_set_data;
    vmt->SetParent = ms_set_parent;
    n->VMT = vmt;
    n->RefCount = 1;
#ifdef CONFIG_DEBUGCHECKS
    n->FourCC = id;
#endif
}
void ms_done_node(node *n) { free((void *)n->VMT); n->VMT = NULL; }
nodecontext *ms_context(const void *p) { return p && ((const node *)p)->VMT ? Node_Context(p) : NULL; }
fourcc_t ms_class(const void *p) { return p && ((const node *)p)->VMT ? Node_ClassId(p) : 0; }
size_t ms_class_size(fourcc_t id) {
    switch (id) {
        case NODE_CLASS: case NODETREE_CLASS: return sizeof(nodetree);
        case EBML_INTEGER_CLASS: case EBML_DATE_CLASS: case EBML_SINTEGER_CLASS:
        case EBML_BOOLEAN_CLASS: return sizeof(ebml_integer);
        case EBML_FLOAT_CLASS: return sizeof(ebml_float);
        case EBML_STRING_CLASS: case EBML_UNISTRING_CLASS: return sizeof(ebml_string);
        case MATROSKA_BLOCK_CLASS: return sizeof(matroska_block);
        case EBML_DUMMY_ID: return sizeof(ebml_dummy);
        case EBML_BINARY_CLASS: case MATROSKA_SEGMENTUID_CLASS: case MATROSKA_BIGBINARY_CLASS:
            return sizeof(ebml_binary);
        case EBML_MASTER_CLASS: case MATROSKA_BLOCKGROUP_CLASS: case MATROSKA_CUEPOINT_CLASS:
        case MATROSKA_CLUSTER_CLASS: case MATROSKA_SEEKPOINT_CLASS: case MATROSKA_ATTACHMENT_CLASS:
        case MATROSKA_TRACKENTRY_CLASS: return sizeof(ebml_master);
        case EBML_ELEMENT_CLASS: case EBML_CRC_CLASS: case EBML_VOID_CLASS: return sizeof(ebml_element);
        default: return 0;
    }
}

void vstprintf_s(tchar_t *out, size_t capacity, const tchar_t *format, va_list args) {
    if (capacity) vsnprintf(out, capacity, format, args);
}
void stprintf_s(tchar_t *out, size_t capacity, const tchar_t *format, ...) {
    va_list args;
    va_start(args,format);
    vstprintf_s(out,capacity,format,args);
    va_end(args);
}
void stcatprintf_s(tchar_t *out, size_t capacity, const tchar_t *format, ...) {
    size_t used = strnlen(out,capacity);
    va_list args;
    va_start(args,format);
    vstprintf_s(out+used,capacity-used,format,args);
    va_end(args);
}
int stscanf(const tchar_t *s, const tchar_t *format, ...) {
    va_list args;
    va_start(args,format);
    int n = vsscanf(s,format,args);
    va_end(args);
    return n;
}

ebml_context MATROSKA_ContextStream;
ebml_semantic EBML_SemanticMatroska[3];
static void init_tables(void) {
    MATROSKA_InitSemantic();
    EBML_SemanticMatroska[0] = (ebml_semantic){1, 0, EBML_getContextHead(), 0};
    EBML_SemanticMatroska[1] = (ebml_semantic){1, 0, MATROSKA_getContextSegment(), 0};
    MATROSKA_ContextStream = (ebml_context){FOURCC('M','K','X','_'), EBML_MASTER_CLASS, 0, 0,
        "Matroska Stream", EBML_SemanticMatroska, EBML_getSemanticGlobals()};
}
void ms_init_semantics(void) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once,init_tables);
}
const ebml_context *MATROSKA_getContextStream(void) { return &MATROSKA_ContextStream; }
