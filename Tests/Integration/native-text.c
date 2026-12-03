#include <assert.h>
#include <string.h>
#include <corec/str/str.h>
#include <corec/helpers/file/file.h>
#include <corec/helpers/charconvert/charconvert.h>
#include <corec/helpers/parser/parser.h>
#include <corec/helpers/parser/strtypes.h>
#include <corec/helpers/parser/strtab.h>
#include <corec/helpers/file/streams.h>

int main(void) {
    char text[120], name[40], ext[16], dir[32];
    assert(IsAlpha('Z') && !IsAlpha('[') && IsSpace('\t') && !IsSpace('\v'));
    assert(IsDigit('9') && !IsDigit('a') && Hex('F') == 15 && Hex('g') == -1);
    assert(FourCCToString(text,sizeof(text),FOURCC('M','K','V','_')) == 3 && !strcmp(text,"MKV"));
    assert(tcsisame_ascii("Matroska","MATRoska") && !tcsisame_ascii("@","\x60"));
    assert(StrListIndex("mkv","mov,mkv info,mp4") == 1 && StrListIndex("mat","mkv") == -1);
    TcsToUpper(text,sizeof(text),"Matroska");
    assert(!strcmp(text,"MATROSKA") && !strcmp(tcslwr(text),"matroska") && tcsbytes(text) == 9);
    charconv *latin = CharConvOpen("ISO-8859-1","UTF-8");
    assert(latin);
    CharConvSS(latin,text,sizeof(text),"caf\xe9");
    assert(!strcmp(text,"caf\xc3\xa9"));
    CharConvClose(latin);
    charconv *utf = CharConvOpen("UTF-8","UTF-16");
    utf16_t units[8] = {0};
    CharConvUS(utf,units,8,"\xf0\x9f\x8e\xac");
    assert(utf16len(units) == 2 && units[0] == 0xd83c && units[1] == 0xdfac);
    CharConvClose(utf);
    utf = CharConvOpen("UTF-16","UTF-8");
    CharConvSU(utf,text,sizeof(text),units);
    assert(!strcmp(text,"\xf0\x9f\x8e\xac"));
    CharConvClose(utf);
    bool_t host = 0;
    assert(!strcmp(GetProtocol("  http://host/video",text,sizeof(text),&host),"host/video") && host && !strcmp(text,"http"));
    SplitPath("http://host/movie.mkv#data",dir,sizeof(dir),name,sizeof(name),ext,sizeof(ext));
    assert(!strcmp(dir,"http://host") && !strcmp(name,"movie") && !strcmp(ext,"mkv"));
    AbsPath(text,sizeof(text),"/doc/movie.mkv","http://host/old/path");
    assert(!strcmp(text,"http://host/doc/movie.mkv"));
    RelPath(text,sizeof(text),text,"http://host/doc");
    assert(!strcmp(text,"movie.mkv"));
    strcpy(text,"file:///music//disc/../movie.mkv");
    ReduceLocalPath(text);
    assert(!strcmp(text,"file:///music/movie.mkv"));
    assert(UpperPath(text,name,sizeof(name)) && !strcmp(text,"file:///music") && !strcmp(name,"movie.mkv"));
    assert(CheckExts("http://host/file.MKV?x","mp4:v;mkv:m;avi:a") == 'm');
    const char *expr = "  ( -007,0x10,#ff8877,@'mkv',3.125)";
    intptr_t i = 0;
    int64_t number = 0;
    cc_fraction frac;
    assert(ExprIsSymbol(&expr, '('));
    ExprSkipSpace(&expr);
    assert(ExprIsInt64Ex(&expr,3,&number) && number == -7 && ExprParamNext(&expr));
    assert(ExprIsHex(&expr,&i) && i == 16 && ExprParamNext(&expr));
    assert(ExprIsRGB(&expr,&i) && ExprParamNext(&expr));
    RGBToString(text,sizeof(text),(rgbval_t)i);
    assert(!strcmp(text,"#FF8877"));
    assert(ExprIsFourCC(&expr,&i) && i == FOURCC('m','k','v','_') && ExprParamNext(&expr));
    assert(ExprIsFrac(&expr,&frac) && frac.Num == 3125 && frac.Den == 1000);
    ExprParamEnd(&expr);
    assert(!*expr);
    const uint8_t raw[] = {0,255,20,56};
    uint8_t back[4] = {0};
    assert(BufferToBase64(text,sizeof(text),raw,4));
    expr = text;
    assert(ExprIsBase64(&expr,back,4) == 4 && !memcmp(raw,back,4) && !*expr);
    parsercontext ctx;
    ParserContext_Init(&ctx,NULL,NULL,NULL);
    assert(StrTab_Size(&ctx.StrTab) == 0 && !*StrTab_Find(&ctx.StrTab, 1, 2));
    stream *mem = (stream *)NodeCreate(&ctx,MEMSTREAM_CLASS);
    char xml[512] = {0};
    assert(Node_Set(mem,MEMSTREAM_DATA,xml,sizeof(xml)) == 0);
    textwriter root = {0}, child = {0};
    root.Stream = mem;
    TextElementXML(&ctx,&root,"tracks");
    TextElementBegin(&child,&root,"track");
    TextAttrib(&child,"name","a&b",TYPE_STRING);
    TextElementEndData(&child,"PCM");
    TextElementEnd(&root);
    assert(!strcmp(xml,"<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<tracks>\n  <track name=\"a&amp;b\">PCM</track>\n</tracks>\n"));
    StreamClose(mem);
    ParserContext_Done(&ctx);
    return 0;
}
