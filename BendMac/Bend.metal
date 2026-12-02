#include <metal_stdlib>
using namespace metal;
struct VertexOut { float4 position [[position]]; float2 uv; };
struct Params {
    float perspective, blur, shadow, style;
    float angleDegrees, workingAngle, stretch, blurStarts, blurSpread;
    float displayWidthMeters, displayHeightMeters, outputHeight, opacity;
};
float entryWeight(float angle, float workingAngle) { return smoothstep(0.0f, 3.0f, workingAngle-angle); }
float blackFade(float angle) { return 1.0f-smoothstep(17.0f,27.0f,angle); }
struct Projection { float4 x, y, denominator; };
float2 projectedUV(float2 uv, constant Projection &q) {
    float3 point = float3(uv,1);
    float d = dot(q.denominator.xyz,point);
    if (abs(d) <= 1e-8f || q.denominator.w/d <= 0) return float2(-1);
    float2 result = float2(dot(q.x.xyz,point),dot(q.y.xyz,point))/d;
    return all(isfinite(result)) ? result : float2(-1);
}
float2 sourceUV(float2 uv, constant Projection &q) {
    float2 result = projectedUV(uv,q);
    if (any(result < -1e-5f) || any(result > 1.00001f)) return float2(-1);
    return clamp(result,0.0f,1.0f);
}
vertex VertexOut bendVertex(uint id [[vertex_id]]) {
    float2 p[3] = {float2(-1,-1),float2(3,-1),float2(-1,3)};
    VertexOut out; out.position=float4(p[id],0,1); out.uv=float2((p[id].x+1)*0.5f,(1-p[id].y)*0.5f); return out;
}
fragment float4 bendFragment(VertexOut in [[stage_in]], texture2d<float> desktop [[texture(0)]], texture2d<float> blurred [[texture(1)]], constant Params &p [[buffer(0)]], constant Projection &q [[buffer(1)]]) {
    constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
    float opacity = clamp(p.opacity,0.0f,1.0f);
    float black = blackFade(p.angleDegrees);
    if (black >= 1) return float4(0,0,0,opacity);
    float2 projected = projectedUV(in.uv,q);
    float2 uv = clamp(projected,0.0f,1.0f);
    float entry = entryWeight(p.angleDegrees,p.workingAngle);
    float fold = clamp((p.workingAngle-p.angleDegrees)/max(1.0f,p.workingAngle-17.0f),0.0f,1.0f)*entry;
    float height = 1.0f-in.uv.y;
    float start = clamp(p.blurStarts,0.0f,1.0f);
    float spread = max(0.25f,clamp(p.blurSpread,0.0f,1.0f))*1.6f;
    float spatial = smoothstep(start-spread*0.5f,start+spread*0.5f,height);
    float radius = 64.0f*fold*mix(0.04f,1.0f,spatial);
    float distance = min(min(projected.x,1-projected.x),min(projected.y,1-projected.y));
    float edgeWidth = max(0.5f*max(fwidth(projected.x),fwidth(projected.y)),
                          2.5f*radius/880.0f*clamp(p.blur,0.0f,1.0f)/0.9f);
    float coverage = entry > 0 ? smoothstep(-edgeWidth,edgeWidth,distance) : (distance >= 0 ? 1.0f : 0.0f);
    if (coverage < 0.0001f) return float4(0,0,0,opacity);
    float3 color;
    if (p.blur < 0.001f || radius <= 0) color = desktop.sample(s,uv).rgb;
    else {
        // Each Gaussian pyramid reduction adds variance at the previous
        // level's scale: sigma² ≈ 1.25*(4^level - 1) / 3. Fractional LOD produces
        // continuous blur from the original pixels without coarse base scaling.
        float sigma = radius*float(blurred.get_width()*2)/880.0f*clamp(p.blur,0.0f,1.0f)/0.9f;
        float lod = 0.5f*log2(1.0f+3.0f*sigma*sigma/1.25f);
        float3 filtered = blurred.sample(s,uv,level(max(0.0f,lod-1.0f))).rgb;
        color = lod < 1.0f ? mix(desktop.sample(s,uv).rgb,filtered,lod) : filtered;
    }
    float edge = min(uv.x,1-uv.x);
    float shade = clamp(p.shadow,0.0f,1.0f)*fold*(0.28f*height+0.18f*exp(-max(0.0f,edge)/0.045f));
    if(p.style > 0.5f && p.style < 1.5f) shade = min(0.85f,shade*1.65f);
    color *= 1-shade;
    if(p.style > 1.5f) color = mix(color,float3(0.86f,0.9f,0.94f),fold*spatial*0.06f);
    return float4(color*coverage*(1-black)*opacity,opacity);
}
// Offline QA invokes the exact function used by the production fragment shader.
kernel void foldUVProof(device const float2 *input [[buffer(0)]], device float2 *output [[buffer(1)]], constant Params &p [[buffer(2)]], constant Projection &q [[buffer(3)]], uint index [[thread_position_in_grid]]) {
    output[index] = sourceUV(input[index],q);
}

// Separable five-tap Gaussian [1,4,6,4,1]/16, collapsed to nine
// bilinear fetches. Filtering precedes downsampling, preserving fine detail's
// mean instead of aliasing it into a coarse solid colour.
kernel void gaussianReduce(texture2d<float,access::sample> source [[texture(0)]],
                           texture2d<float,access::write> target [[texture(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= target.get_width() || gid.y >= target.get_height()) return;
    constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
    float2 size = float2(target.get_width(),target.get_height());
    float2 uv = (float2(gid)+0.5f)/size;
    float2 offset = 0.6f/size;
    float4 center = source.sample(s,uv)*0.140625f;
    float4 sides = (source.sample(s,uv+float2(offset.x,0))+source.sample(s,uv-float2(offset.x,0))
                 + source.sample(s,uv+float2(0,offset.y))+source.sample(s,uv-float2(0,offset.y)))*0.1171875f;
    float4 corners = (source.sample(s,uv+offset)+source.sample(s,uv-offset)
                   + source.sample(s,uv+float2(offset.x,-offset.y))
                   + source.sample(s,uv+float2(-offset.x,offset.y)))*0.09765625f;
    target.write(center+sides+corners,gid);
}
