#version 460 core

// The sphere of the 360 degree photo viewer on the computers (panorama_viewer.widget.dart, _SpherePainter): each
// output pixel is turned into the direction it looks at, then into the point of the equirectangular image that
// direction falls on, all in high precision. The mesh of drawVertices it replaces there handed its texture coordinates
// to the rasteriser, and software OpenGL (Mesa llvmpipe) rounded them to a few texels of an 8191 px wide panorama:
// square blocks at normal zoom. Only the uCrop part of the sphere is textured, from the uTexture part of the image (the
// left eye of a 3D panorama); the rest stays transparent, the black of the viewer. Where the image is shrunk on screen
// (more than about one texel per pixel), four points of the pixel are read and averaged, as the mipmaps of the mesh
// did, so that fine detail does not sparkle.

#include <flutter/runtime_effect.glsl>

precision highp float;

// Output width and height, in pixels
uniform vec2 uSize;
// The yaw and the pitch of the view (radians, right and up positive), its focal length in output pixels, 1.0 to read
// four points of each pixel
uniform vec4 uView;
// The part of the sphere the image covers: left, top, width, height, as fractions of the whole sphere
uniform vec4 uCrop;
// The part of the image that textures it: left, top, width, height, as fractions of the image
uniform vec4 uTexture;
// Half a texel of the image, as fractions of the image (x, y): how far the reads stay from the edge of uTexture
uniform vec2 uInset;

uniform sampler2D uImage;

out vec4 fragColor;

const float PI = 3.14159265358979;

// The colour the point at frag (output pixels) looks at, premultiplied; transparent off the crop
vec4 look(vec2 frag) {
  vec2 c = frag - uSize * 0.5;
  vec3 ray = normalize(vec3(c.x, -c.y, uView.z));
  float cp = cos(uView.y);
  float sp = sin(uView.y);
  vec3 w = vec3(ray.x, ray.y * cp + ray.z * sp, ray.z * cp - ray.y * sp);
  // Fractions of the whole sphere: x from the back on the left (longitude -180) round to it, y from the top
  float x = fract(0.5 + (atan(w.x, w.z) + uView.x) / (2.0 * PI));
  float y = 0.5 - asin(clamp(w.y, -1.0, 1.0)) / PI;
  // Fractions of the crop: x measured from its left edge round the sphere, so that a crop may straddle the back
  vec2 a = vec2(fract(x - uCrop.x) / uCrop.z, (y - uCrop.y) / uCrop.w);
  if (a.x > 1.0 || a.y < 0.0 || a.y > 1.0) {
    return vec4(0.0);
  }
  vec2 uv = clamp(uTexture.xy + a * uTexture.zw, uTexture.xy + uInset, uTexture.xy + uTexture.zw - uInset);
  return texture(uImage, uv);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  if (uView.w > 0.5) {
    fragColor = 0.25 * (look(frag + vec2(-0.25, -0.25)) + look(frag + vec2(0.25, -0.25)) +
                        look(frag + vec2(-0.25, 0.25)) + look(frag + vec2(0.25, 0.25)));
  } else {
    fragColor = look(frag);
  }
}
