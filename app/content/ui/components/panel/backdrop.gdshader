shader_type spatial;

// glass.gdshader for a background (a widget's card, the menu): it writes depth, so
// what is behind it can't draw over it. Transparent things are drawn in order of
// render priority before distance, so without depth the labels of a widget behind
// the menu (a higher priority than the menu's panel) would show through it.
render_mode diffuse_burley, specular_schlick_ggx, blend_mix, cull_disabled, shadows_disabled, depth_draw_always;

#define BACKDROP
#include "res://content/ui/components/panel/glass.gdshaderinc"
