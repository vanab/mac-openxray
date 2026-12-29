#include "common.h"
#include "iostructs\v_tree_flat.h"

#ifdef XR_MAC_LIT_TREES
uniform float4 mac_tree_lit[32 * 7];
#endif
uniform float3x4	m_xform;
uniform float3x4	m_xform_v;
uniform float4 		consts; 	// {1/quant,1/quant,???,???}
uniform float4 		c_scale,c_bias,wind,wave;
uniform float2 		c_sun;		// x=*, y=+

v2p_flat _main (v_tree I)
{
	I.Nh	=	unpack_D3DCOLOR(I.Nh);
	I.T		=	unpack_D3DCOLOR(I.T);
	I.B		=	unpack_D3DCOLOR(I.B);

	v2p_flat 		o;

	// Transform to world coords
#ifdef XR_MAC_LIT_TREES
    int row = gl_InstanceID * 7;
    float3x4 treeModel = transpose(mat3x4(mac_tree_lit[row], mac_tree_lit[row + 1], mac_tree_lit[row + 2]));
    float3x3 treeView = transpose(mat3(mac_tree_lit[row + 3].xyz, mac_tree_lit[row + 4].xyz, mac_tree_lit[row + 5].xyz));
    float4 treeLight = mac_tree_lit[row + 6];
#else
    float3x4 treeModel = m_xform;
    float3x3 treeView = float3x3(m_xform_v);
    float4 treeLight = float4(c_scale.w, c_bias.w, c_sun);
#endif
    float3 pos = mul(treeModel, I.P);
    float base = treeModel[3][1];
	float 	dp		= calc_cyclic  (wave.w+dot(pos,float3(wave)));
	float 	H 		= pos.y - base;			// height of vertex (scaled, rotated, etc.)
	float 	frac 	= I.tc.z*consts.x;		// fractional (or rigidity)
	float 	inten 	= H * dp;			// intensity
	float2 	result	= calc_xz_wave	(wind.xz*inten, frac);
#ifdef		USE_TREEWAVE
			result	= float2(0);
#endif
	float4 	f_pos 	= float4(pos.x+result.x, pos.y, pos.z+result.y, 1);

	// Final xform(s)
	// Final xform
	float3	Pe		= mul		(m_V,  f_pos				);
	float 	hemi 	= I.Nh.w*treeLight.x + treeLight.y;
    //float 	hemi 	= I.Nh.w;
	o.hpos			= mul		(m_VP, f_pos				);
	o.N 			= mul		(treeView, unpack_bx2(I.Nh)	);
#if defined(USE_R2_STATIC_SUN) && !defined(USE_LM_HEMI)
	o.tcdh			= float4	((I.tc * consts).xyyy		);
#else
	o.tcdh			= float2	((I.tc * consts).xyyy		);
#endif
	o.position		= float4	(Pe, hemi					);

#if defined(USE_R2_STATIC_SUN) && !defined(USE_LM_HEMI)
	float 	suno 	= I.Nh.w * treeLight.z + treeLight.w	;
	o.tcdh.w		= suno;					// (,,,dir-occlusion)
#endif

	#ifdef USE_TDETAIL
	o.tcdbump	= o.tcdh.xy*dt_params.xy;					// dt tc
	#endif

	return o;
}
