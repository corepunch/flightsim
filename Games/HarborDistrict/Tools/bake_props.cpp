// Offline diffuse bake. One BVH per detail level, no runtime occlusion or wear shader.
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>

using V = float __attribute__((ext_vector_type(3)));
using std::min;
using std::max;
static float dot(V a,V b) { return a.x*b.x+a.y*b.y+a.z*b.z; }
static V cross(V a,V b) { return a.yzx*b.zxy-a.zxy*b.yzx; }
static V unit(V a) { return a/std::sqrt(dot(a,a)); }
static float sat(float a) { return std::clamp(a,0.f,1.f); }
static V mix(V a,V b,float t) { return a+(b-a)*t; }

struct Vertex {
    float x,y,z,nx,ny,nz,u,v,r,g,b,material,s,t;
    V pos() const { return {x,y,z}; }
};
struct Face { Vertex p[3]; float wear[3]; };
static_assert(sizeof(Face)==45*sizeof(float));
struct Triangle { V p,e,f,center; };
struct Node {
    V lo,hi;
    int start,end,left,right;
};

struct Scene {
    std::vector<Triangle> triangles;
    std::vector<Node> nodes;
    int build(int start,int end) {
        V lo=1e6f,hi=-1e6f;
        for(int i=start;i<end;++i) {
            auto &t=triangles[i];
            for(V p:{t.p,t.p+t.e,t.p+t.f})
                for(int j=0;j<3;++j) { lo[j]=min(lo[j],p[j]); hi[j]=max(hi[j],p[j]); }
        }
        int index=nodes.size();
        nodes.push_back({lo,hi,start,end,-1,-1});
        if(end-start>6) {
            V span=hi-lo;
            int k=span.y>span.x?1:0;
            if(span.z>span[k]) k=2;
            int mid=(start+end)/2;
            std::nth_element(triangles.begin()+start,triangles.begin()+mid,triangles.begin()+end,
                [k](const Triangle &a,const Triangle &b){return a.center[k]<b.center[k];});
            int left=build(start,mid),right=build(mid,end);
            nodes[index].left=left;
            nodes[index].right=right;
        }
        return index;
    }

    float trace(int index,V origin,V dir,V inv,float distance) const {
        auto &node=nodes[index];
        V a=(node.lo-origin)*inv,b=(node.hi-origin)*inv;
        float enter=max(max(min(a.x,b.x),min(a.y,b.y)),max(0.f,min(a.z,b.z)));
        float leave=min(min(max(a.x,b.x),max(a.y,b.y)),min(distance,max(a.z,b.z)));
        if(enter>leave) return distance;
        if(node.left>=0) {
            distance=trace(node.left,origin,dir,inv,distance);
            return trace(node.right,origin,dir,inv,distance);
        }
        for(int i=node.start;i<node.end;++i) {
            auto &t=triangles[i];
            V h=cross(dir,t.f),s=origin-t.p;
            float det=dot(t.e,h);
            if(std::abs(det)<1e-10f) continue;
            float u=dot(s,h)/det;
            if(u<0 || u>1) continue;
            V q=cross(s,t.e);
            float v=dot(dir,q)/det;
            if(v<0 || u+v>1) continue;
            float d=dot(t.f,q)/det;
            if(d>.0003f && d<distance) distance=d;
        }
        return distance;
    }

    float visibility(V p,V n) const {
        constexpr int count=96;
        static const auto rays=[] {
            std::array<V,count> ray;
            for(int i=0;i<count;++i) {
                float a=i*2.39996323f,r=std::sqrt((i+.5f)/count);
                ray[i]={r*std::cos(a),r*std::sin(a),std::sqrt(1-r*r)};
            }
            return ray;
        }();
        V u=unit(cross(n,std::abs(n.y)<.89f?V{0,1,0}:V{1,0,0})),v=cross(n,u);
        V origin=p+n*.0012f;
        float sum=0;
        for(V r:rays) {
            V d=u*r.x+v*r.y+n*r.z;
            // A whole bay can block the sky. Only the supporting plane
            // needs a short contact radius, or it darkens high shelves too.
            constexpr float full=.6f, reach=1.65f;
            float hit=trace(0,origin,d,1.f/(d+1e-12f),reach);
            float t=sat((reach-hit)/(reach-full));
            float floor=d.y<0 ? sat(1+origin.y/(d.y*.42f)) : 0;
            sum+=max(t*t*(3-2*t),floor*floor);
        }
        return 1-sum/count;
    }
};

static float hash(int x,int y,int z) {
    unsigned h=x*0x85ebca77u+y*0x9e3779b9u+z*0xc2b2ae3du;
    h=(h^(h>>16))*0x7feb352du;
    h=(h^(h>>15))*0x846ca68bu;
    return (h^(h>>16))*(1.f/4294967296.f);
}
static float noise(V p) {
    V cell={std::floor(p.x),std::floor(p.y),std::floor(p.z)};
    V f=p-cell;
    f=f*f*(3.f-2.f*f);
    float value=0;
    for(int k=0;k<2;k++) for(int j=0;j<2;j++) {
        float a=hash(cell.x,cell.y+j,cell.z+k),b=hash(cell.x+1,cell.y+j,cell.z+k);
        value+=(a+(b-a)*f.x)*(j?f.y:1-f.y)*(k?f.z:1-f.z);
    }
    return value;
}

// Masks are already antialiased at the final texel size. Measure the two
// binding axes in the packed chart so a rotated or leaning book reads the
// same way without scaling its type.
struct Label {
    unsigned width,height;
    std::vector<unsigned char> coverage;
    float ink(const Face &face,float u,float down) const {
        float across=0,length=0;
        for(int i=0;i<3;i++) {
            const auto &a=face.p[i],&b=face.p[(i+1)%3];
            float pixels=std::hypot(a.s-b.s,a.t-b.t);
            if(a.v==b.v) across=pixels/std::abs(a.u-b.u);
            if(a.u==b.u) length=pixels/std::abs(a.v-b.v);
        }
        // The small distant mesh retains the bands and cloth colour.
        if(length<width || across<height) return 0;
        int x=std::lround((down-.45f)*length)+int(width/2);
        int y=std::lround((.50f-u)*across)+int(height/2);
        if(x<0 || y<0 || x>=int(width) || y>=int(height)) return 0;
        return coverage[y*width+x]/255.f;
    }
};

static V binding(const Face &face,const Label &label,int style,V cloth,float u,float down) {
    V gold={.89f,.56f,.19f},ivory={.88f,.77f,.54f},ink={.016f,.008f,.005f};
    float rim=min(u,1-u),end=min(down,1-down);
    bool light=cloth.x>.5f;
    V foil=light ? ink : style%2 ? ivory : gold;
    V ground=cloth;
    if(style==1 && down>.105f && down<.79f) {
        ground=ivory;
        foil=ink;
    }
    if(style==2 && down>.115f && down<.78f) ground*=.41f;
    if(end<.022f || (style!=3 && std::abs(end-.065f)<.011f))
        ground=light ? ink : gold;
    if(style==2 && (std::abs(down-.11f)<.012f || std::abs(down-.79f)<.012f))
        ground=gold;
    if(style!=1 && std::abs(u-.5f)+4*std::abs(down-.858f)<.14f)
        ground=light ? ink : ivory;
    float coverage=label.ink(face,u,down);
    return mix(ground,foil,coverage)*(.50f+.50f*sat(rim*5));
}

// All irregularities live in object space so a runoff streak crosses UV seams.
static V finish(const Face &face,V weight,V p,float ao,float edge,const std::vector<Label> &labels) {
    const auto &f=face.p[0];
    V color={f.r,f.g,f.b};
    float cloud=noise(p*5.9f),grain=noise(p*69.f),fleck=noise(p*144.f);
    float dirt=(1-sat(p.y*4.8f))*(.2f+.8f*cloud);
    float abrasion=sat((.53f*grain+.27f*cloud+.2f*fleck-.48f)*5.f);
    if(f.material==0) {
        float u=0,v=0;
        for(int i=0;i<3;i++) { u+=weight[i]*face.p[i].u; v+=weight[i]*face.p[i].v; }
        float wave=v+.023f*noise(V{u*2,v*6,1})+.004f*std::sin(u*8+v*15);
        float rings=noise(V{u*1.6f,wave*65,3});
        color*=.59f+.64f*rings+.26f*noise(V{u*5,wave*154,7})+.09f*fleck;
        color=mix(color,V{.57f,.34f,.153f},edge*abrasion*.52f);
    } else if(f.material==1) {
        color*=.64f+.37f*cloud+.26f*grain+.125f*fleck;
        color=mix(color,V{.59f,.265f,.126f},edge*(.09f+.31f*abrasion));
    } else if(f.material>=5) {
        float u=0,v=0;
        for(int i=0;i<3;i++) { u+=weight[i]*face.p[i].u; v+=weight[i]*face.p[i].v; }
        if(f.material==5) {
            // Cloth board with a pressed hinge and an inset border.
            float margin=min(min(u,1-u),min(v,1-v));
            color*=1-.47f*sat(1-std::abs(u-.07f)*19);
            if(std::abs(margin-.14f)<.024f) color=mix(color,V{.85f,.565f,.17f},.56f);
        } else if(f.material==6) {
            float paper=sat((min(u,1-u)-.09f)*19)*sat((.97f-v)*24);
            V pages=V{.81f,.686f,.475f}*(.85f+.25f*noise(V{u*23,0,0}));
            color=mix(color,pages,paper);
        } else {
            unsigned id=unsigned(f.material)-7;
            color=binding(face,labels.at(id),id%4,color,u,1-v);
        }
        color*=.81f+.12f*cloud+.15f*grain+.10f*fleck;
    } else if(f.material==4) {
        float nap=noise(p*V{11,16,12}+cloud*1.6f);
        float pile=.54f+.44f*cloud+.36f*nap+.22f*grain+.085f*fleck;
        if(f.u>=0) {
            float seam=0;
            for(int i=0;i<3;i++) seam+=weight[i]*face.p[i].v;
            float dist=std::abs(seam);
            float folds=noise(p*V{32,24,31}+V{f.u,0,1}+seam*9.f);
            float crease=sat(1.f-std::abs(folds-.53f)*8.f)*sat(1.f-dist*7.f);
            pile*=1.f-.34f*crease-.32f*sat(1.f-dist*78.f);
        }
        color*=pile;
        color+=V{.005f,.016f,.019f}*sat((nap-.35f)*2.f);
    } else if(f.material==3) {
        color*=.893f+.085f*cloud+.093f*grain+.045f*fleck;
        color+=edge*.009f;
    } else {
        float runoff=noise(p*V{37,4,37});
        color*=.76f+.17f*cloud+.16f*grain+.095f*fleck-.18f*dirt*runoff;
        float chips=sat((edge*.66f+.18f*dirt+abrasion*.59f+.14f*runoff-.84f)*5);
        // Dark oxide stays dark when scratched. Bright enamel exposes bare metal.
        float contrast=sat(3.f*max({f.r,f.g,f.b}));
        V exposed=mix(V{.092f,.047f,.023f},V{.36f,.345f,.313f},sat(grain*2-.42f));
        color=mix(color,exposed,chips*(.11f+.7f*contrast));
        color+=edge*V{.013f,.011f,.009f};
    }
    float shade=(.10f+.90f*ao)*(1-.31f*dirt);
    return color*shade;
}

struct Pixel {
    float cost=1e6f;
    int face=-1;
    V weights;
};

static void bake(std::vector<Face> &faces,int size,std::vector<unsigned char> &out,const std::vector<Label> &labels) {
    Scene scene;
    std::vector<Pixel> pixels(size*size);
    for(int i=0;i<(int)faces.size();i++) {
        const auto &f=faces[i];
        auto &a=f.p[0],&b=f.p[1],&c=f.p[2];
        scene.triangles.push_back({a.pos(),b.pos()-a.pos(),c.pos()-a.pos(),(a.pos()+b.pos()+c.pos())/3});
        float ds=b.s-a.s,dt=b.t-a.t,es=c.s-a.s,et=c.t-a.t;
        float det=ds*et-es*dt;
        if(std::abs(det)<1e-8f) std::abort();
        int x0=max(0,(int)min({a.s,b.s,c.s})-3),x1=min(size-1,(int)max({a.s,b.s,c.s})+3);
        int y0=max(0,(int)min({a.t,b.t,c.t})-3),y1=min(size-1,(int)max({a.t,b.t,c.t})+3);
        for(int y=y0;y<=y1;++y) for(int x=x0;x<=x1;++x) {
            float s=x+.5f-a.s,t=y+.5f-a.t;
            float u=(s*et-t*es)/det,v=(t*ds-s*dt)/det;
            V weights={1-u-v,u,v};
            float cost=0;
            if(min({weights.x,weights.y,weights.z})<0) {
                // Pick the nearest point on the edge for filtered chart padding.
                cost=1e5f;
                for(int j=0;j<3;j++) {
                    int k=(j+1)%3;
                    float dx=f.p[k].s-f.p[j].s,dy=f.p[k].t-f.p[j].t;
                    float px=x+.5f-f.p[j].s,py=y+.5f-f.p[j].t;
                    float r=sat((px*dx+py*dy)/(dx*dx+dy*dy));
                    px-=r*dx; py-=r*dy;
                    if(px*px+py*py<cost) {
                        cost=px*px+py*py;
                        weights=0.f; weights[j]=1-r; weights[k]=r;
                    }
                }
            }
            auto &pixel=pixels[y*size+x];
            if(cost<=9 && cost<pixel.cost) pixel={cost,i,weights};
        }
    }
    scene.build(0,scene.triangles.size());
    for(int i=0;i<size*size;++i) {
        const auto &pixel=pixels[i];
        if(pixel.face<0) continue;
        auto &f=faces[pixel.face];
        V p=0.f,n=0.f;
        for(int j=0;j<3;j++) {
            auto &v=f.p[j];
            p+=pixel.weights[j]*v.pos();
            n+=pixel.weights[j]*V{v.nx,v.ny,v.nz};
        }
        n=unit(n);
        float ao=scene.visibility(p,n);
        float edge=0;
        for(int j=0;j<3;j++) if(f.wear[j]>0) {
            V a=f.p[(j+1)%3].pos(),b=f.p[(j+2)%3].pos(),h=cross(p-a,unit(b-a));
            edge=max(edge,f.wear[j]*sat(1-std::sqrt(dot(h,h))/.019f));
        }
        V color=finish(f,pixel.weights,p,ao,edge,labels);
        for(int j=0;j<3;j++) out[i*3+j]=std::round(255*std::pow(sat(color[j]),1.f/2.2f));
    }
}

int main() {
    unsigned header[3];
    if(fread(header,sizeof header,1,stdin)!=1 || (header[0]!=256 && header[0]!=512)) return 1;
    std::vector<unsigned char> out(header[0]*header[0]*3,60);
    unsigned labelCount;
    if(fread(&labelCount,sizeof labelCount,1,stdin)!=1 || labelCount>256) return 1;
    std::vector<Label> labels(labelCount);
    for(auto &label:labels) {
        unsigned size[2];
        if(fread(size,sizeof size,1,stdin)!=1 || size[0]>512 || size[1]>512) return 1;
        label.width=size[0];
        label.height=size[1];
        label.coverage.resize(label.width*label.height);
        if(fread(label.coverage.data(),1,label.coverage.size(),stdin)!=label.coverage.size()) return 1;
    }
    for(unsigned count:{header[1],header[2]}) if(count) {
        if(count>65535) return 1;
        std::vector<Face> faces(count);
        if(fread(faces.data(),sizeof(Face),count,stdin)!=count) return 1;
        bake(faces,header[0],out,labels);
    }
    return fwrite(out.data(),1,out.size(),stdout)==out.size()?0:1;
}
