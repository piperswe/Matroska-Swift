// Exercises the public C headers without importing Swift or the bridge's private helpers.
#include <assert.h>
#include <string.h>
#include <corec/helpers/parser/parser.h>
#include <corec/helpers/file/streams.h>
#include <ebml2/ebml.h>
#include <matroska2/matroska.h>

int main(int argc, char **argv) {
    parsercontext context;
    ParserContext_Init(&context,NULL,NULL,NULL);
    assert(MATROSKA_Init(&context) == 0);
    assert(strcmp(Node_GetDataStr((node *)&context,CONTEXT_LIBMATROSKA_VERSION),
                  "libmatroska2 v0.22.3") == 0);
    stream *memory = (stream *)NodeCreate(&context, MEMSTREAM_CLASS);
    uint8_t bytes[8] = {0};
    assert(memory);
    assert(Node_Set(memory, MEMSTREAM_DATA, bytes, sizeof(bytes)) == 0);
    size_t used = 0;
    assert(Stream_Write(memory, "abc", 3, &used) == 0 && used == 3);
    assert(Stream_Seek(memory, -2, SEEK_CUR) == 1);
    char text[8];
    assert(Stream_Read(memory, text, 2, &used) == 0 && !memcmp(text, "bc", 2));
    assert(Stream_Seek(memory, 2, SEEK_END) == 8);
    assert(Stream_Read(memory, text, 1, &used) == ERR_END_OF_FILE && used == 0);
    StreamClose(memory);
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
    ebml_master *copy = (ebml_master *)EBML_ElementCopy(info);
    assert(copy && MATROSKA_SegmentInfoTimestampScale(copy) == 500000);
    NodeDelete((node *)copy);
    assert(EBML_MasterUseChecksum(info, 1));
    uint8_t document[128] = {0};
    memory = (stream *)NodeCreate(&context, MEMSTREAM_CLASS);
    assert(Node_Set(memory, MEMSTREAM_DATA, document, sizeof(document)) == 0);
    filepos_t count = 0;
    assert(EBML_ElementRender((ebml_element *)info, memory, 1, 0, 1, PROFILE_MATROSKA_V4, &count) == 0);
    assert(count == 18 && document[0] == 0x15 && document[5] == 0xbf);
    assert(Node_Set(memory, MEMSTREAM_DATA, document, (size_t)count) == 0);
    ebml_master *read = (ebml_master *)EBML_FindNextId(memory, MATROSKA_getContextInfo(), sizeof(document));
    assert(read && EBML_ElementReadData(read, memory, NULL, 0, SCOPE_ALL_DATA, 1) == 0);
    assert(EBML_MasterIsChecksumValid(read) && MATROSKA_SegmentInfoTimestampScale(read) == 500000);
    assert(EBML_ElementPosition((ebml_element *)scale) == 11);
    document[count-1] ^= 1;
    assert(EBML_ElementReadData(read, memory, NULL, 0, SCOPE_ALL_DATA, 1) == 0);
    assert(!EBML_MasterIsChecksumValid(read));
    NodeDelete((node *)read);
    StreamClose(memory);
    NodeDelete((node *)info);
    assert(argc == 2);
    stream *file = StreamOpen(&context, argv[1], SFLAG_RDONLY);
    assert(file);
    ebml_element *header = EBML_FindNextId(file, EBML_getContextHead(), SIZE_MAX);
    assert(header && EBML_ElementIsType(header, EBML_getContextHead()));
    EBML_ElementSkipData(header, file, NULL, NULL, 0);
    NodeDelete((node *)header);
    ebml_master *segment = (ebml_master *)EBML_FindNextId(file, MATROSKA_getContextSegment(), SIZE_MAX);
    assert(segment && EBML_ElementReadData(segment, file, NULL, 0, SCOPE_ALL_DATA, 1) == 0);
    ebml_master *tracks = (ebml_master *)EBML_MasterFindChild(segment, MATROSKA_getContextTracks());
    ebml_master *entry = (ebml_master *)EBML_MasterFindChild(tracks, MATROSKA_getContextTrackEntry());
    ebml_string *codec = (ebml_string *)EBML_MasterFindChild(entry, MATROSKA_getContextCodecID());
    char codecName[32] = {0};
    assert(codec);
    EBML_StringGet(codec, codecName, sizeof(codecName));
    assert(strcmp(codecName, "A_PCM/INT/LIT") == 0);
    NodeDelete((node *)segment);
    StreamClose(file);
    ParserContext_Done(&context);
    return 0;
}
