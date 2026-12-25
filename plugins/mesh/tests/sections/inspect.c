#include "../../format/StaticSections.h"
#include <assert.h>
#include <fcntl.h>
#include <inttypes.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

static int inside(MSSpan span, const uint8_t *base, size_t n) {
    return span.p>=base && (size_t)(span.p-base)<=n && span.n<=n-(size_t)(span.p-base);
}
int main(int argc,char **argv) {
    assert(argc==2 || argc==3);
    int fd=open(argv[1],O_RDONLY); struct stat st;
    assert(fd>=0 && fstat(fd,&st)==0);
    if(!st.st_size){close(fd);return 1;}
    size_t n=(size_t)st.st_size;
    const uint8_t *base=mmap(NULL,n,PROT_READ,MAP_PRIVATE,fd,0);
    close(fd); assert(base!=MAP_FAILED);
    uint8_t source[32]; for(size_t i=0;i<32;++i) source[i]=(uint8_t)i;
    MSBudget b={8u<<20,8,70000,12,1000000,200000,100000,12};
    if(argc==3) {
        if(!strcmp(argv[2],"bytes"))b.fileBytes=(uint32_t)n-1;
        else if(!strcmp(argv[2],"sections"))b.sections=0;
        else if(!strcmp(argv[2],"part-vertices"))b.verticesPerSection=2;
        else if(!strcmp(argv[2],"groups"))b.groupsPerSection=0;
        else if(!strcmp(argv[2],"indices"))b.indicesPerGroup=2;
        else if(!strcmp(argv[2],"vertices"))b.totalVertices=2;
        else if(!strcmp(argv[2],"triangles"))b.totalTriangles=0;
        else if(!strcmp(argv[2],"slots"))b.materialSlots=0;
        else return 2;
    }
    MSFile f={0}; bool ok=MSValidate(base,n,source,b,&f);
    if(!ok){assert(!f.sections && !f.body.n && !f.body.p);munmap((void *)base,n);return 1;}
    uint64_t vertices=0,indices=0,groups=0,bytes=0; MSSpan c=f.body;
    assert(inside(c,base,n));
    for(uint32_t i=0;i<f.sections;++i) {
        MSSection s; assert(MSNextSection(&c,&s));
        assert(inside(s.attributes,base,n) && inside(s.colors,base,n));
        vertices+=s.vertices; bytes+=s.attributes.n+s.colors.n; groups+=s.groups;
        MSSpan e=s.elements;
        for(uint32_t j=0;j<s.groups;++j) {
            MSGroup g; assert(MSNextGroup(&e,s.width,&g) && inside(g.indices,base,n));
            indices+=g.count; bytes+=g.indices.n;
        }
        assert(!e.n);
    }
    assert(!c.n);
    printf("sections=%u groups=%" PRIu64 " vertices=%" PRIu64 " indices=%" PRIu64 " borrowed=%" PRIu64 " archive=%zu\n",
           f.sections,groups,vertices,indices,bytes,n);
    munmap((void *)base,n);return 0;
}
