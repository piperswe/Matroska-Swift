// Exercises the public C headers without importing Swift or the bridge's private helpers.
#include <assert.h>
#include <string.h>
#include <corec/helpers/parser/parser.h>
#include <ebml2/ebml.h>
#include <matroska2/matroska.h>

int main(void) {
    parsercontext context;
    ParserContext_Init(&context,NULL,NULL,NULL);
    assert(MATROSKA_Init(&context) == 0);
    assert(strcmp(Node_GetDataStr((node *)&context,CONTEXT_LIBMATROSKA_VERSION),
                  "libmatroska2 v0.22.3") == 0);
    uint8_t bytes[8];
    size_t width = EBML_CodedSizeLength(16383,0,1);
    assert(width == 3);
    assert(EBML_CodedValueLength(16383,width,bytes,1) == 3);
    filepos_t unknown;
    assert(EBML_ReadCodedSizeValue(bytes,&width,&unknown) == 16383 && unknown == 2097151);
    ebml_master *info = (ebml_master *)EBML_ElementCreate(&context,MATROSKA_getContextInfo(),0,PROFILE_MATROSKA_V4);
    assert(info && MATROSKA_SegmentInfoTimestampScale(info) == 1000000);
    ebml_integer *scale = (ebml_integer *)EBML_MasterGetChild(info,MATROSKA_getContextTimestampScale(),PROFILE_MATROSKA_V4);
    assert(scale && EBML_IntegerValue(scale) == 1000000);
    EBML_IntegerSetValue(scale,500000);
    assert(MATROSKA_SegmentInfoTimestampScale(info) == 500000);
    assert(EBML_MasterCount(info) == 1);
    assert(EBML_MasterFindChild(info,MATROSKA_getContextTimestampScale()) == (ebml_element *)scale);
    NodeDelete((node *)info);
    ParserContext_Done(&context);
    return 0;
}
