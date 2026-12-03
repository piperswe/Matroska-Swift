#include <assert.h>
#include <string.h>
#include <corec/node/node.h>
#include <corec/helpers/parser/parser.h>

#define TEST_CLASS FOURCC('T','E','S','T')
#define CHILD_CLASS FOURCC('C','H','L','D')
#define LEVEL 0x130
#define NAME  0x131
typedef struct { nodetree base; int level; } test_node;
static int created, deleted, changed, notices, collections, deleting;
static err_t will_delete(void *cookie, nodeevt *evt) {
    assert(cookie == &deleting && evt->Id == NODE_DELETING);
    ++deleting;
    return ERR_NONE;
}
static err_t create(void *p) { ++created; return ERR_NONE; }
static void destroy(void *p) { ++deleted; }
static err_t update(void *p, dataid id) { ++changed; return ERR_NONE; }
static err_t observe(void *cookie, nodeevt *evt) {
    assert(cookie == &notices && evt->Id == LEVEL);
    ++notices;
    return ERR_NONE;
}
static int collect(void *cookie, int level) {
    assert(cookie == &collections);
    if (!level) return COLLECT_SOFT;
    ++collections;
    return COLLECT_FOUND;
}

META_START(Test_Class,TEST_CLASS)
META_CLASS(SIZE,sizeof(test_node))
META_CLASS(CREATE,create)
META_CLASS(DELETE,destroy)
META_PARAM(NAME,LEVEL,T("Level"))
META_PARAM(TYPE,LEVEL,TYPE_INT)
META_DATA_UPDATE_FLAGS(TYPE_INT,LEVEL,test_node,level,update,DFLAG_NOTIFY|DFLAG_CMP)
META_PARAM(NAME,NAME,T("Name"))
META_PARAM(TYPE,NAME,TYPE_STRING)
META_DYNAMIC(TYPE_STRING,NAME)
META_END(NODETREE_CLASS)

META_START(Child_Class,CHILD_CLASS)
META_END(TEST_CLASS)

int main(void) {
    nodecontext ctx;
    NodeContext_Init(&ctx,NULL,NULL,NULL);
    NodeRegisterClassEx(&ctx.Base,Child_Class);
    assert(NodeContext_FindClass(&ctx, CHILD_CLASS));
    NodeRegisterClassEx(&ctx.Base,Test_Class);
    assert(NodeIsClass(&ctx, CHILD_CLASS, TEST_CLASS));
    const nodeclass *cls = NodeContext_FindClass(&ctx, TEST_CLASS);
    assert(cls && NodeClass_Parent(cls) == NODETREE_CLASS);
    assert(NodeClass_Meta(cls,LEVEL,META_PARAM_TYPE) == TYPE_INT);
    assert(NodeIsClass(&ctx,TEST_CLASS,NODE_CLASS));
    node *root = NodeCreate(&ctx,NODETREE_CLASS);
    test_node *item = (test_node *)NodeTree_CreateChild(root,"Main",TEST_CLASS,NULL);
    assert(item && created == 1 && Node_InheritedVMT((node *)item,TEST_CLASS));
    assert(NodeTree_ChildByName(root,"main",TEST_CLASS,0) == (nodetree *)item);
    assert(NodeTree_ChildByClass(root,TEST_CLASS) == (nodetree *)item);
    datadef def;
    assert(NodeFindDef((node *)item,"level",&def) && def.Id == LEVEL);
    Node_AddNotify_Update((node *)item,LEVEL,observe,&notices);
    int i = 27, result = 0;
    assert(Node_SET(item, LEVEL, &i) == ERR_NONE && item->level == i);
    assert(Node_GET(item,LEVEL,&result) == ERR_NONE && result == i);
    assert(changed == 1 && notices == 2);
    assert(Node_SET(item,LEVEL,&i) == ERR_NONE && changed == 1);
    Node_RemoveNotify((node *)item,LEVEL,observe,&notices);
    assert(!Node_Notify((node *)item,LEVEL));
    const char value[] = "frame";
    assert(Node_Set(item,NAME,value,sizeof(value)) == ERR_NONE);
    assert(!strcmp(Node_GetDataStr((node *)item,NAME),value));
    assert(Node_AddData((node *)item,NAME,TYPE_INT,&i));
    assert(!strcmp(Node_GetDataStr((node *)item,NAME),value));
    Node_RemoveData((node *)item,NAME,TYPE_INT);
    assert(!Node_GetData((node *)item,NAME,TYPE_INT));
    test_node owned;
    assert(Node_Constructor(&ctx,(node *)&owned,sizeof(owned),TEST_CLASS) == ERR_NONE);
    Node_Copy((node *)&owned,(node *)item,NULL);
    assert(owned.level == 27 && !strcmp(Node_GetDataStr((node *)&owned,NAME),value));
    assert(NodeTree_CreateChild(&owned, "nested", CHILD_CLASS, NULL));
    Node_AddNotify((node *)&owned, NODE_DELETING, will_delete, &deleting);
    Node_Destructor((node *)&owned);
    assert(deleting == 1 && deleted == 2);
    Mem_AddCollector(&ctx,collect,&collections);
    assert(NodeHibernate(&ctx) && collections == 1);
    Mem_RemoveCollector(&ctx,collect,&collections);
    NodeDelete(root);
    assert(created == 3 && deleted == 3);
    NodeContext_Done(&ctx);
    return 0;
}
