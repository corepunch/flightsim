textures/andromeda_prd/light1
{
	qer_editorimage textures/andromeda_prd/light2.tga
	q3map_lightimage textures/andromeda_prd/light2_blend.tga

	q3map_surfacelight 3700	
	{
		map $lightmap
		rgbGen identity
	}
	{
		map textures/andromeda_prd/light2.tga
		blendFunc GL_DST_COLOR GL_ZERO
		rgbGen identity
	}
	{
		map textures/andromeda_prd/light2_blend.tga
		blendFunc GL_ONE GL_ONE
	}
} 