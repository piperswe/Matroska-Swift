#include "Bridge.h"
#include <corec/node/node_internal.h>
#include <stdio.h>
#include <stdlib.h>
#include <pthread.h>
#include <string.h>

extern err_t ms_set_parent(void *, void *, void *);
extern err_t ms_get(void *, dataid, void *, size_t);
extern err_t ms_set(void *, dataid, const void *, size_t);
extern void *ms_set_data(void *, dataid, datatype, const void *);

extern void ms_install_element(ebml_element_vmt *);
extern void ms_install_stream(stream_vmt *);
filepos_t ms_stream_seek(void *p, filepos_t at, int whence) { return Stream_Seek(p, at, whence); }
err_t ms_stream_read(void *p, void *data, size_t n, size_t *used) { return Stream_Read(p, data, n, used); }
err_t ms_stream_write(void *p, const void *data, size_t n, size_t *used) { return Stream_Write(p, data, n, used); }

size_t ms_vmt_size(fourcc_t id) {
    return ms_is_part(id, STREAM_CLASS) ? sizeof(stream_vmt) :
        ms_is_part(id, EBML_ELEMENT_CLASS) ? sizeof(ebml_element_vmt) : sizeof(nodetree_vmt);
}
void ms_node_header(node *n, const void *vmt, fourcc_t id) {
    n->VMT = vmt;
    n->RefCount = 1;
#ifdef CONFIG_DEBUGCHECKS
    n->FourCC = id;
    n->Magic = 0xF0DE0A6C;
#endif
}
extern void ms_install_base(node_vmt *);
extern void ms_install_tree(nodetree_vmt *);
void ms_init_node(node *n, nodecontext *context, fourcc_t id) {
    nodetree_vmt *vmt = calloc(1, ms_vmt_size(id));
    if (!vmt) return;
    vmt->Base.Context = context;
    vmt->Base.ClassId = id;
    vmt->Base.Get = ms_get;
    vmt->Base.Set = ms_set;
    vmt->Base.SetData = ms_set_data;
    ms_install_base(&vmt->Base);
    if (ms_is_part(id, STREAM_CLASS)) ms_install_stream((stream_vmt *)vmt);
    else {
        vmt->SetParent = ms_set_parent;
        ms_install_tree(vmt);
        if (ms_is_part(id, EBML_ELEMENT_CLASS)) ms_install_element((ebml_element_vmt *)vmt);
    }
    ms_node_header(n, vmt, id);
}
void ms_done_node(node *n) { free((void *)n->VMT); n->VMT = NULL; }
nodecontext *ms_context(const void *p) { return p && ((const node *)p)->VMT ? Node_Context(p) : NULL; }
fourcc_t ms_class(const void *p) { return p && ((const node *)p)->VMT ? Node_ClassId(p) : 0; }
size_t ms_class_size(fourcc_t id) {
    switch (id) {
        case STDIN_ID: case STDOUT_ID: case STDERR_ID: case FILE_CLASS: case MEMSTREAM_CLASS: return sizeof(stream);
        case NODECONTEXT_CLASS: return sizeof(nodecontext);
        case NODEMODULE_CLASS: return sizeof(nodemodule);
        case STREAM_CLASS: return sizeof(stream);
        case NODE_CLASS: return sizeof(node);
        case NODETREE_CLASS: return sizeof(nodetree);
        case EBML_INTEGER_CLASS: case EBML_DATE_CLASS: case EBML_SINTEGER_CLASS:
        case EBML_BOOLEAN_CLASS: return sizeof(ebml_integer);
        case EBML_FLOAT_CLASS: return sizeof(ebml_float);
        case EBML_STRING_CLASS: case EBML_UNISTRING_CLASS: return sizeof(ebml_string);
        case MATROSKA_BLOCK_CLASS: return sizeof(matroska_block);
        case EBML_DUMMY_ID: return sizeof(ebml_dummy);
        case EBML_CRC_CLASS: case EBML_BINARY_CLASS: case MATROSKA_SEGMENTUID_CLASS: case MATROSKA_BIGBINARY_CLASS:
            return sizeof(ebml_binary);
        case EBML_MASTER_CLASS: case MATROSKA_BLOCKGROUP_CLASS: case MATROSKA_CUEPOINT_CLASS:
        case MATROSKA_CLUSTER_CLASS: case MATROSKA_SEEKPOINT_CLASS: case MATROSKA_ATTACHMENT_CLASS:
        case MATROSKA_TRACKENTRY_CLASS: return sizeof(ebml_master);
        case EBML_ELEMENT_CLASS: case EBML_VOID_CLASS: return sizeof(ebml_element);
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

// Public data layout sizes from Core-C, copyright 2008-2010 CoreCodec (BSD-3-Clause).
static const uint16_t ParamSize[MAX_PARAMTYPE] =
{
    0,					//TYPE_NONE
    sizeof(bool_t),		//TYPE_BOOLEAN
    sizeof(int),		//TYPE_INT
    sizeof(cc_fraction),//TYPE_FRACTION
    MAXDATA,			//TYPE_STRING
    sizeof(cc_rect),	//TYPE_RECT
    sizeof(cc_point),	//TYPE_POINT
    sizeof(rgbval_t),	//TYPE_RGB
    sizeof(fourcc_t),	//TYPE_FOURCC
    sizeof(filepos_t),	//TYPE_FILEPOS
    sizeof(node*),		//TYPE_NODE
    0,                  //TYPE_META
    sizeof(pin),		//TYPE_PACKET
    0,                  //TYPE_TICK
    sizeof(nodenotify), //TYPE_NODENOTIFY
    sizeof(void*),		//TYPE_PTR
    MAXDATA,			//TYPE_BINARY
    sizeof(notify),		//TYPE_NOTIFY
    sizeof(int8_t),		//TYPE_INT8
    sizeof(int16_t),	//TYPE_INT16
    sizeof(int32_t),	//TYPE_INT32
    sizeof(int64_t),	//TYPE_INT64
    sizeof(nodefunc),	//TYPE_FUNC
    sizeof(node*),      //TYPE_NODE_REF
    sizeof(bool_t),     //TYPE_BOOL_BIT
    sizeof(pin),        //TYPE_PIN
    0,                  //TYPE_EVENT
    MAXDATA,            //TYPE_EXPR
    sizeof(cc_point16), //TYPE_POINT16
    sizeof(int16_t)*4,  //TYPE_RECT16
    sizeof(array),      //TYPE_ARRAY
    MAXDATA,			//TYPE_EXPRSTRING
    MAXDATA,			//TYPE_EXPRPARAM
    sizeof(datetime_t), //TYPE_DATETIME
    sizeof(int_fast32_t), //TYPE_DBNO
    sizeof(cc_guid),    //TYPE_GUID
    sizeof(int),        //TYPE_FIX16
    0,                  //TYPE_LUA_REF
    sizeof(notifyex),   //TYPE_NOTIFYEX
    0,                  //TYPE_ENUM
    sizeof(multi_enum_set), //TYPE_ENUM_MULTI_SET
    sizeof(size_t),     //TYPE_SIZE
};

size_t NodeTypeSize(datatype type) { type &= TYPE_MASK; return type < MAX_PARAMTYPE ? ParamSize[type] : 0; }
fourcc_t ms_context_class(void) { return NODECONTEXT_CLASS; }
bool_t ms_is_part(fourcc_t id, fourcc_t base) {
    if (!id) return 0;
    if (id == base || base == NODE_CLASS) return 1;
    switch(id) {
        case STDIN_ID: case STDOUT_ID: case STDERR_ID: case FILE_CLASS: case MEMSTREAM_CLASS: return base == STREAM_CLASS;
        case STREAM_CLASS: case NODE_CLASS: case NODECONTEXT_CLASS: return 0;
        case NODETREE_CLASS: return 0;
        case EBML_ELEMENT_CLASS: return base == NODETREE_CLASS;
        case MATROSKA_CLUSTER_CLASS: case MATROSKA_CUEPOINT_CLASS: case MATROSKA_SEEKPOINT_CLASS:
        case MATROSKA_TRACKENTRY_CLASS: case MATROSKA_BLOCKGROUP_CLASS: case MATROSKA_ATTACHMENT_CLASS:
            return ms_is_part(EBML_MASTER_CLASS,base);
        case EBML_BOOLEAN_CLASS: case EBML_DATE_CLASS: case EBML_SINTEGER_CLASS:
            return ms_is_part(EBML_INTEGER_CLASS,base);
        case EBML_UNISTRING_CLASS: return ms_is_part(EBML_STRING_CLASS,base);
        case MATROSKA_BLOCK_CLASS: case MATROSKA_SEGMENTUID_CLASS: case MATROSKA_BIGBINARY_CLASS: case EBML_DUMMY_ID:
            return ms_is_part(EBML_BINARY_CLASS,base);
        default: return ms_is_part(EBML_ELEMENT_CLASS,base);
    }
}

/* The default heap's empty-array sentinel refers to its own C object. */
extern void *ms_heap_alloc(const void *, size_t);
extern void ms_heap_free(const void *, void *, size_t);
extern void *ms_heap_reallocate(const void *, void *, size_t, size_t);
extern void ms_heap_write(const void *, void *, const void *, size_t, size_t);
static const cc_memheap default_heap = {
    ms_heap_alloc, ms_heap_free, ms_heap_reallocate, ms_heap_write,
    &default_heap, (size_t)1 << (sizeof(size_t) * 8 - 1)
};
const cc_memheap *MemHeap_GetDefault(void) { return &default_heap; }

int ms_element_compare(void *a, void *b) { return EBML_ElementCmp(a, b); }

/* C callers pass printf argument lists using their platform's variadic ABI. */
static err_t write_formatted(textwriter *writer, stream *output, const char *fmt, va_list args) {
    va_list copy;
    va_copy(copy, args);
    int n = vsnprintf(NULL, 0, fmt, copy);
    va_end(copy);
    if (n < 0) return ERR_INVALID_DATA;
    char *text = malloc((size_t)n + 1);
    if (!text) return ERR_OUT_OF_MEMORY;
    vsnprintf(text, (size_t)n + 1, fmt, args);
    err_t result = writer ? TextWrite(writer, text) : Stream_Write(output, text, (size_t)n, NULL);
    free(text);
    return result;
}
err_t TextPrintf(textwriter *writer, const char *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    err_t err = write_formatted(writer, NULL, fmt, args);
    va_end(args);
    return err;
}
err_t Stream_Printf(stream *s, const char *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    err_t err = write_formatted(NULL, s, fmt, args);
    va_end(args);
    return err;
}

const ms_builtin *ms_builtins(size_t *count) {
    static const ms_builtin rows[] = {
        {NODE_CLASS,0}, {NODETREE_CLASS,NODE_CLASS}, {NODEMODULE_CLASS,NODE_CLASS},
        {NODECONTEXT_CLASS,NODEMODULE_CLASS}, {STREAM_CLASS,NODE_CLASS}, {FILE_CLASS,STREAM_CLASS},
        {MEMSTREAM_CLASS,STREAM_CLASS}, {STDIN_ID,STREAM_CLASS}, {STDOUT_ID,STREAM_CLASS}, {STDERR_ID,STREAM_CLASS}, {EBML_ELEMENT_CLASS,NODETREE_CLASS},
        {EBML_MASTER_CLASS,EBML_ELEMENT_CLASS}, {EBML_INTEGER_CLASS,EBML_ELEMENT_CLASS},
        {EBML_SINTEGER_CLASS,EBML_INTEGER_CLASS}, {EBML_BOOLEAN_CLASS,EBML_INTEGER_CLASS},
        {EBML_DATE_CLASS,EBML_SINTEGER_CLASS}, {EBML_FLOAT_CLASS,EBML_ELEMENT_CLASS},
        {EBML_STRING_CLASS,EBML_ELEMENT_CLASS}, {EBML_UNISTRING_CLASS,EBML_STRING_CLASS},
        {EBML_BINARY_CLASS,EBML_ELEMENT_CLASS}, {EBML_DUMMY_ID,EBML_BINARY_CLASS},
        {EBML_VOID_CLASS,EBML_ELEMENT_CLASS}, {EBML_CRC_CLASS,EBML_ELEMENT_CLASS},
        {MATROSKA_BLOCK_CLASS,EBML_BINARY_CLASS}, {MATROSKA_BLOCKGROUP_CLASS,EBML_MASTER_CLASS},
        {MATROSKA_CUEPOINT_CLASS,EBML_MASTER_CLASS}, {MATROSKA_CLUSTER_CLASS,EBML_MASTER_CLASS},
        {MATROSKA_SEEKPOINT_CLASS,EBML_MASTER_CLASS}, {MATROSKA_ATTACHMENT_CLASS,EBML_MASTER_CLASS},
        {MATROSKA_TRACKENTRY_CLASS,EBML_MASTER_CLASS}, {MATROSKA_SEGMENTUID_CLASS,EBML_BINARY_CLASS},
        {MATROSKA_BIGBINARY_CLASS,EBML_BINARY_CLASS}
    };
    *count = sizeof(rows) / sizeof(*rows);
    return rows;
}
void NodeReportError(anynode *p, node *source, fourcc_t group, int number, ...) {
    nodecontext *ctx = ms_context(p);
    if (ctx && ctx->ReportError) {
        va_list args;
        va_start(args,number);
        ctx->ReportError(ctx,source,group,number,args);
        va_end(args);
    }
}
