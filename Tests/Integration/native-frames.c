#include <assert.h>
#include <string.h>
#include <corec/helpers/parser/parser.h>
#include <corec/helpers/file/streams.h>
#include <matroska2/matroska.h>

#define PROFILE PROFILE_MATROSKA_V4
#define FIND(parent, name) EBML_MasterFindChild((ebml_master *)(parent), MATROSKA_getContext##name())
#define ADD(parent, name) EBML_MasterAddElt((ebml_master *)(parent), MATROSKA_getContext##name(), 0, PROFILE)

int main(int argc, char **argv) {
    assert(argc == 2);
    parsercontext ctx;
    ParserContext_Init(&ctx, NULL, NULL, NULL);
    assert(MATROSKA_Init(&ctx) == ERR_NONE);
    stream *input = StreamOpen(&ctx, argv[1], SFLAG_RDONLY);
    ebml_element *head = EBML_FindNextId(input, EBML_getContextHead(), SIZE_MAX);
    assert(head);
    EBML_ElementSkipData(head, input, NULL, NULL, 0);
    NodeDelete((node *)head);
    ebml_element *segment = EBML_FindNextId(input, MATROSKA_getContextSegment(), SIZE_MAX);
    assert(segment && EBML_ElementReadData(segment, input, NULL, 0, SCOPE_PARTIAL_DATA, 0) == ERR_NONE);
    ebml_master *tracks = (ebml_master *)FIND(segment, Tracks), *info = (ebml_master *)FIND(segment, Info);
    matroska_cluster *cluster = (matroska_cluster *)FIND(segment, Cluster);
    assert(cluster && MATROSKA_LinkClusterReadSegmentInfo(cluster, info, 1) == 0);
    MATROSKA_LinkClusterBlocks(cluster, info, tracks, 1, PROFILE);
    matroska_block *b = MATROSKA_GetBlockForTimestamp(cluster, 2000000, 1);
    matroska_trackentry *entry = (matroska_trackentry *)FIND(tracks, TrackEntry);
    assert(b && MATROSKA_BlockReadTrack(b) == (ebml_element *)entry);
    assert(MATROSKA_BlockGetFrameCount(b) == 1 && MATROSKA_BlockGetLength(b, 0) == 16);
    assert(MATROSKA_BlockTrackNum(b) == 1 && MATROSKA_BlockKeyframe(b) && !MATROSKA_BlockLaced(b));
    matroska_frame f;
    assert(MATROSKA_BlockGetFrame(b, 0, &f, 0) == 0 && f.Data == NULL && f.Timestamp == 2000000);
    assert(MATROSKA_BlockGetFrame(b, 1, &f, 0) == ERR_INVALID_PARAM);
    assert(MATROSKA_BlockSkipToFrame(b, input, 0) == 0);
    uint8_t sample[2], encoded[256];
    size_t used;
    assert(Stream_Read(input, sample, 2, &used) == 0 && sample[0] == 2 && sample[1] == 0);
    assert(MATROSKA_BlockReadData(b, input, PROFILE) == 0);
    assert(MATROSKA_BlockGetFrame(b, 0, &f, 1) == 0 && f.Size == 16 && f.Data[0] == 2);
    assert(MATROSKA_BlockProcessFrameDurations(b, input, PROFILE) == 0);
    assert(MATROSKA_BlockGetFrameEnd(b, 0) == 3000000);
    assert(MATROSKA_BlockReleaseData(b, 1) == 0);
    assert(MATROSKA_BlockReadData(b, input, PROFILE) == 0);

    ebml_element *seekHead = ADD(segment, SeekHead);
    matroska_seekpoint *seek = (matroska_seekpoint *)ADD(seekHead, Seek);
    assert(MATROSKA_LinkMetaSeekElement(seek, (ebml_element *)cluster) == 0);
    assert(MATROSKA_MetaSeekUpdate(seek) == 0 && MATROSKA_MetaSeekIsClass(seek, MATROSKA_getContextCluster()));
    assert(MATROSKA_MetaSeekAbsolutePos(seek) == EBML_ElementPosition((ebml_element *)cluster));
    ebml_element *cues = ADD(segment, Cues);
    matroska_cuepoint *cue = (matroska_cuepoint *)ADD(cues, CuePoint);
    assert(MATROSKA_LinkCueSegmentInfo(cue, info) == 0 && MATROSKA_LinkCuePointBlock(cue, b) == 0);
    assert(MATROSKA_CuePointUpdate(cue, segment, PROFILE) == 0 && MATROSKA_CueTrackNum(cue) == 1);
    assert(MATROSKA_CuePosInSegment(cue) == MATROSKA_MetaSeekPosInSegment(seek));
    assert(MATROSKA_CueTimestamp(cue) == 2000000 && MATROSKA_CuesGetTimestampStart(cues, 1999999) == cue);

    matroska_block *output = (matroska_block *)ADD(cluster, SimpleBlock);
    assert(MATROSKA_LinkBlockReadTrack(output, (ebml_master *)entry, 1, PROFILE) == 0);
    assert(MATROSKA_LinkBlockReadSegmentInfo(output, info, 1) == 0);
    uint8_t first[] = {0xaa, 1, 2}, second[] = {0xaa, 3, 4};
    matroska_frame frames[] = {{first,3,5000000,1000000},{second,3,6000000,1000000}};
    for (int i = 0; i < 2; ++i) assert(MATROSKA_BlockAppendFrame(output, &frames[i], 0) == 0);
    assert(MATROSKA_BlockGetFrameStart(output,1) == 6000000);
    assert(MATROSKA_TrackGetBlockCompression(entry, PROFILE) == MATROSKA_TRACK_ENCODING_COMP_NONE);
    MATROSKA_TrackSetCompressionHeader(entry, first, 1, PROFILE);
    assert(MATROSKA_TrackGetBlockCompression(entry, PROFILE) == MATROSKA_TRACK_ENCODING_COMP_HEADERSTRIP);
    stream *memory = (stream *)NodeCreate(&ctx, MEMSTREAM_CLASS);
    assert(Node_Set(memory, MEMSTREAM_DATA, encoded, sizeof(encoded)) == 0);
    filepos_t length = 0;
    assert(EBML_ElementRender((ebml_element *)output, memory, 1, 0, 1, PROFILE, &length) == 0);
    const uint8_t expected[] = {0xa3,0x89,0x81,0,5,4,1,1,2,3,4};
    assert(length == sizeof(expected) && !memcmp(encoded,expected,sizeof(expected)));
    assert(Node_Set(memory, MEMSTREAM_DATA, encoded, (size_t)length) == 0);
    matroska_block *read = (matroska_block *)EBML_FindNextId(memory, MATROSKA_getContextSimpleBlock(), SIZE_MAX);
    assert(read && EBML_ElementReadData(read,memory,NULL,0,SCOPE_PARTIAL_DATA,0) == 0);
    assert(MATROSKA_LinkBlockReadTrack(read,(ebml_master *)entry,1,PROFILE) == 0);
    assert(MATROSKA_BlockReadData(read,memory,PROFILE) == 0 && MATROSKA_BlockGetFrame(read,1,&f,1) == 0);
    assert(f.Size == 3 && !memcmp(f.Data,second,3));
    NodeDelete((node *)read);
    StreamClose(memory);
    NodeDelete((node *)segment);
    StreamClose(input);
    ParserContext_Done(&ctx);
    return 0;
}
