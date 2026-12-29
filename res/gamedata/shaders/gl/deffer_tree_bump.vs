#include "common.h"
#include "iostructs\v_tree_bump.h"

#ifdef XR_MAC_LIT_TREES
uniform float4 mac_tree_lit[32 * 7];
#endif
uniform float3x4	m_xform		;
uniform float3x4	m_xform_v	;
uniform float4 		consts; 	// {1/quant,1/quant,???,???}
uniform float4 		c_scale,c_bias,wind,wave;
uniform float2 		c_sun;		// x=*, y=+

v2p_bumped 	_main 	(v_tree I)
{
	I.Nh	=	unpack_D3DCOLOR(I.Nh);
	I.T		=	unpack_D3DCOLOR(I.T);
	I.B		=	unpack_D3DCOLOR(I.B);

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
	float 	dp		= calc_cyclic  	(wave.w+dot(pos,float3(wave)));
	float 	H 		= pos.y - base	;		// height of vertex (scaled, rotated, etc.)
	float 	frac 	= I.tc.z*consts.x;		// fractional (or rigidity)
	float 	inten 	= H * dp;				// intensity
	float2 	result	= calc_xz_wave	(wind.xz*inten, frac);
#ifdef		USE_TREEWAVE
			result	= float2(0.0);
#endif
	float4 	w_pos 	= float4(pos.x+result.x, pos.y, pos.z+result.y, 1);
	float2 	tc 		= (I.tc * consts).xy;
	float 	hemi 	= I.Nh.w * treeLight.x + treeLight.y;
//	float 	hemi 	= I.Nh.w;

	// Eye-space pos/normal
	v2p_bumped 		O;
	float3	Pe		= mul		(m_V,  	w_pos		);
#if defined(USE_R2_STATIC_SUN) && !defined(USE_LM_HEMI)
	O.tcdh			= float4	(tc.xyyy			);
#else
	O.tcdh			= float2	(tc.xyyy			);
#endif
	O.hpos 			= mul		(m_VP,	w_pos		);
	O.position		= float4	(Pe, 	hemi		);

#if defined(USE_R2_STATIC_SUN) && !defined(USE_LM_HEMI)
	float 	suno 	= I.Nh.w * treeLight.z + treeLight.w	;
	O.tcdh.w		= suno;					// (,,,dir-occlusion)
#endif

	// Calculate the 3x3 transform from tangent space to eye-space
	// TangentToEyeSpace = object2eye * tangent2object
	//		     = object2eye * transpose(object2tangent) (since the inverse of a rotation is its transpose)
	float3 	N 		= unpack_bx4(I.Nh);	// just scale (assume normal in the -0.5, 0.5)
	float3 	T 		= unpack_bx4(I.T);	//
	float3 	B 		= unpack_bx4(I.B);	//
	float3x3 xform	= mul	(treeView, float3x3(T,B,N));

	// The pixel shader operates on the bump-map in [0..1] range
	// Remap this range in the matrix, anyway we are pixel-shader limited :)
	// ...... [ 2  0  0  0]
	// ...... [ 0  2  0  0]
	// ...... [ 0  0  2  0]
	// ...... [-1 -1 -1  1]
	// issue: strange, but it's slower :(
	// issue: interpolators? dp4? VS limited? black magic?

	// Feed this transform to pixel shader
	O.M1 			= xform[0];
	O.M2 			= xform[1];
	O.M3 			= xform[2];

#ifdef 	USE_TDETAIL
	O.tcdbump		= O.tcdh.xy * dt_params.xy;		// dt tc
#endif

	return O;
}
