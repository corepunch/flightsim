// Offline ambient occlusion for Crosswind's texture charts. No runtime light direction.
#include <simd/simd.h>
#include <stdio.h>
#include <stdlib.h>

enum { Size = 256, Rays = 96 };
typedef simd_float3 Vec;
typedef simd_float2 UV;
typedef struct { Vec p, ab, ac, lo, hi; UV uv[3]; } Triangle;
typedef struct Node {
    Vec lo, hi;
    int start, end;
    struct Node *left, *right;
} Node;

static Triangle *mesh;
static Node *nodes;
static int used;
static Vec rays[Rays];
static float shade[Size][Size];
static int samples[Size][Size];

static Node *build(int start, int end) {
    Node *node = &nodes[used++];
    node->lo = mesh[start].lo;
    node->hi = mesh[start].hi;
    for (int i = start+1; i < end; i++) {
        node->lo = simd_min(node->lo, mesh[i].lo);
        node->hi = simd_max(node->hi, mesh[i].hi);
    }
    node->start = start;
    node->end = end;
    if (end-start > 6) {
        Vec span = node->hi - node->lo;
        int axis = span.x > span.y ? 0 : 1;
        if (span.z > span[axis]) axis = 2;
        qsort_b(mesh+start, end-start, sizeof(Triangle), ^int(const void *a, const void *b) {
            const Triangle *s = a, *t = b;
            float d = (s->lo[axis]+s->hi[axis]) - (t->lo[axis]+t->hi[axis]);
            return (d > 0) - (d < 0);
        });
        int mid = (start+end)/2;
        node->left = build(start, mid);
        node->right = build(mid, end);
    }
    return node;
}

static float nearest(const Node *node, Vec p, Vec ray, Vec inv, float limit) {
    Vec a = (node->lo-p)*inv, b = (node->hi-p)*inv;
    float near = simd_reduce_max(simd_min(a,b)), far = simd_reduce_min(simd_max(a,b));
    if (near > limit || far < 0 || near > far) return limit;
    if (node->left) {
        limit = nearest(node->left, p, ray, inv, limit);
        return nearest(node->right, p, ray, inv, limit);
    }
    for (int i = node->start; i < node->end; i++) {
        Triangle t = mesh[i];
        Vec h = simd_cross(ray, t.ac), s = p-t.p;
        float det = simd_dot(t.ab, h);
        if (fabsf(det) < 1e-8f) continue;
        float u = simd_dot(s,h)/det;
        if (u < 0 || u > 1) continue;
        Vec q = simd_cross(s, t.ab);
        float v = simd_dot(ray,q)/det;
        if (v < 0 || u+v > 1) continue;
        float d = simd_dot(t.ac,q)/det;
        if (d > .001f && d < limit) limit = d;
    }
    return limit;
}

static float visibility(Vec p, Vec n) {
    // Limit contact shadows to nearby structure and fade them with distance in metres.
    const float radius = 1.05f;
    float blocked = 0, total = 0;
    for (int k = 0; k < Rays; k++) {
        Vec ray = rays[k];
        float cosine = simd_dot(ray,n);
        if (cosine <= 0) continue;
        float hit = nearest(nodes, p + .003f*n, ray, 1.f/ray, radius);
        blocked += cosine*(1-hit/radius);
        total += cosine;
    }
    return 1 - .73f*blocked/total;
}

static float area(UV a, UV b) { return a.x*b.y - a.y*b.x; }

static void rasterize(Triangle t) {
    UV a = t.uv[0], b = t.uv[1], c = t.uv[2];
    float det = area(b-a,c-a);
    if (fabsf(det) < 1e-7f) return; // Hardware swatches only cast shadows.
    UV lo = simd_min(a,simd_min(b,c)), hi = simd_max(a,simd_max(b,c));
    Vec normal = simd_normalize(simd_cross(t.ab,t.ac));
    for (int y = (int)lo.y; y <= hi.y && y < Size; y++) {
        for (int x = (int)lo.x; x <= hi.x && x < Size; x++) {
            UV d = (UV){x+.5f,y+.5f}-a;
            float u = area(d,c-a)/det, v = area(b-a,d)/det;
            if (u < 0 || v < 0 || u+v > 1) continue;
            shade[y][x] += visibility(t.p + u*t.ab + v*t.ac, normal);
            samples[y][x]++;
        }
    }
}

int main(void) {
    // Python sends three corners (xyz, atlas xy) per triangle.
    unsigned int count;
    if (!fread(&count, sizeof count, 1, stdin) || !count) return 1;
    mesh = calloc(count, sizeof *mesh);
    nodes = calloc(2*count, sizeof *nodes);
    if (!mesh || !nodes) return 1;
    for (unsigned int i = 0; i < count; i++) {
        Vec p[3];
        for (int k = 0; k < 3; k++) {
            float f[5];
            if (!fread(f, sizeof f, 1, stdin)) return 1;
            p[k] = (Vec){f[0],f[1],f[2]};
            mesh[i].uv[k] = (UV){f[3],f[4]};
        }
        mesh[i].p = p[0];
        mesh[i].ab = p[1]-p[0];
        mesh[i].ac = p[2]-p[0];
        mesh[i].lo = simd_min(p[0],simd_min(p[1],p[2]));
        mesh[i].hi = simd_max(p[0],simd_max(p[1],p[2]));
    }
    build(0,count);
    for (int i = 0; i < Rays; i++) {
        float z = 2*(i+.5f)/Rays-1, r = sqrtf(1-z*z), a = (i+.5f)*2.39996323f;
        rays[i] = (Vec){r*cosf(a), r*sinf(a), z};
    }
    for (unsigned int i = 0; i < count; i++) rasterize(mesh[i]);
    for (int y = 0; y < Size; y++) {
        for (int x = 0; x < Size; x++) {
            int n = samples[y][x];
            putchar(n ? lroundf(255*shade[y][x]/n) : 255);
        }
    }
    free(nodes);
    free(mesh);
    return ferror(stdout);
}
