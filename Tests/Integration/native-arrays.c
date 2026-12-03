#include <assert.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <corec/array/array.h>
#include <corec/memheap.h>

static unsigned allocations, resizes, releases;
static void *allocate(const void *heap, size_t n) { ++allocations; return malloc(n); }
static void *resize(const void *heap, void *p, size_t old, size_t n) { ++resizes; return realloc(p, n); }
static void release(const void *heap, void *p, size_t n) { ++releases; free(p); }
static int compare(const void *param, const void *a, const void *b) {
    int x = *(const int *)a, y = *(const int *)b;
    return (x > y) - (x < y);
}
int main(void) {
    cc_memheap custom = {allocate, release, resize, NULL, NULL, (size_t)1 << (sizeof(size_t)*8-1)};
    custom.Heap = &custom;
    for (int i = 0; i < 3; ++i) {
        const cc_memheap *heap = i == 0 ? NULL : (i == 1 ? MemHeap_GetDefault() : &custom);
        array a, duplicate;
        ArrayInitEx(&a, heap);
        ArrayInit(&duplicate);
        int numbers[] = {4, 2, 1, 2, 3};
        assert(ArrayAppend(&a, numbers, sizeof(numbers), 0));
        assert(ArrayCopy(&duplicate, &a) && ArrayEq(&duplicate, &a));
        ArraySort(&a, int, compare, NULL, 1);
        assert(ARRAYCOUNT(a, int) == 4 && ARRAYBEGIN(a, int)[0] == 1);
        bool_t found;
        int key = 3;
        assert(ArrayFind(&a, int, &key, compare, NULL, &found) == 2 && found);
        assert(ArrayRemove(&a, int, &key, compare, NULL));
        assert(ArrayAdd(&a, int, &key, compare, NULL, 0) == 2);
        assert(ArrayInsert(&a, 0, ARRAYBEGIN(a, int)+3, sizeof(int), 0));
        assert(ARRAYBEGIN(a,int)[0] == 4 && ArrayAlloc(&a, 1024, 0));
        ArrayDrop(&a);
        assert(ArrayAppendStr(&a, "mat", 1, 0) && ArrayAppendStr(&a, "roska", 1, 0));
        assert(!strcmp(ARRAYBEGIN(a,char), "matroska") && ARRAYCOUNT(a,char) == 9);
        ArrayClear(&duplicate);
        ArrayClear(&a);
        assert(ARRAYEMPTY(a) && ArrayEq(&a, NULL));
        assert(ArrayResize(&a, 8, 0));
        ArrayZero(&a);
        assert(ARRAYBEGIN(a,char)[7] == 0);
        ArrayClear(&a);
    }
    assert(allocations == 2 && resizes > 0 && releases == 2);
    cc_fifo q;
    Fifo_Init(&q);
    uint8_t source[250] = {0};
    assert(Fifo_Write(&q, source, sizeof(source), 1));
    Fifo_Readed(&q, 248);
    assert(Fifo_Write(&q, "next", 4, 1));
    assert(FIFO_SIZE(q) == 6 && !memcmp(FIFO_BEGIN(q)+2, "next", 4));
    Fifo_Drop(&q);
    assert(!FIFO_SIZE(q));
    Fifo_Clear(&q);
    return 0;
}
