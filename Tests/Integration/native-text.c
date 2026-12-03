#include <assert.h>
#include <string.h>
#include <corec/str/str.h>
#include <corec/helpers/file/file.h>
#include <corec/helpers/charconvert/charconvert.h>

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
    return 0;
}
