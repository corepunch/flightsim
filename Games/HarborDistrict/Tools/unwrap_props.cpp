// Offline xatlas bridge. The caller retains shading splits and material attributes
// so we return one chart and one coordinate per input triangle corner.
#include "ThirdParty/xatlas/xatlas.h"
#include <algorithm>
#include <cstdio>
#include <memory>
#include <vector>

using namespace xatlas;
struct Corner { float x,y,z; uint32_t group; };
struct Result { float u,v; int32_t chart; };

int main() {
    uint32_t header[2];
    if(fread(header,sizeof header,1,stdin)!=1) return 1;
    const auto count=header[0];
    const bool project=header[1]!=0;
    if(!count || count%3 || count>1000000) return 1;
    std::vector<Corner> corners(count);
    if(fread(corners.data(),sizeof(Corner),count,stdin)!=count) return 1;
    std::vector<uint32_t> indices(count),groups(count/3);
    for(uint32_t i=0;i<count;i++) {
        indices[i]=i;
        groups[i/3]=corners[i].group;
    }
    SetPrint(nullptr,false);
    std::unique_ptr<Atlas,decltype(&Destroy)> atlas(Create(),Destroy);
    PackOptions pack;
    uint32_t density=256,edge=0;
    if(project) {
        MeshDecl mesh;
        mesh.vertexCount=count;
        mesh.vertexPositionData=corners.data();
        mesh.vertexPositionStride=sizeof(Corner);
        mesh.faceMaterialData=groups.data();
        mesh.indexCount=count;
        mesh.indexData=indices.data();
        mesh.indexFormat=IndexFormat::UInt32;
        if(AddMesh(atlas.get(),mesh)!=AddMeshError::Success) return 2;
        ChartOptions options;
        options.maxIterations=3;
        options.normalDeviationWeight=1;
        options.maxCost=4;
        options.fixWinding=true;
        pack.texelsPerUnit=density;
        Generate(atlas.get(),options,pack);
    } else {
        UvMeshDecl mesh;
        mesh.vertexCount=count;
        mesh.vertexUvData=corners.data();
        mesh.vertexStride=sizeof(Corner);
        mesh.faceMaterialData=groups.data();
        mesh.indexCount=count;
        mesh.indexData=indices.data();
        mesh.indexFormat=IndexFormat::UInt32;
        if(AddUvMesh(atlas.get(),mesh)!=AddMeshError::Success) return 2;
        ComputeCharts(atlas.get());
        // Fit one sheet without letting a fixed resolution shrink individual charts.
        pack.padding=3;
        for(density=128;density>=16;density-=4) {
            pack.texelsPerUnit=density;
            PackCharts(atlas.get(),pack);
            uint32_t extent=std::max(atlas->width,atlas->height)+6;
            if(extent>512) continue;
            // Spend up to one eighth of the density budget to save a mip level.
            if(extent<=256) { edge=256; break; }
            if(density>112 && extent<=256*128/112) continue;
            edge=512;
            break;
        }
        if(!edge) return 3;
    }
    if(atlas->meshCount!=1 || atlas->atlasCount!=1) return 4;
    const auto &mesh=atlas->meshes[0];
    if(mesh.indexCount!=count) return 5;
    std::vector<Result> result(count);
    for(uint32_t i=0;i<count;i++) {
        const auto &v=mesh.vertexArray[mesh.indexArray[i]];
        if(v.atlasIndex!=0 || v.chartIndex<0 || v.xref!=i) return 6;
        result[i]={v.uv[0],v.uv[1],v.chartIndex};
    }
    uint32_t info[]={edge,density};
    if(fwrite(info,sizeof info,1,stdout)!=1) return 7;
    return fwrite(result.data(),sizeof(Result),count,stdout)==count?0:7;
}
