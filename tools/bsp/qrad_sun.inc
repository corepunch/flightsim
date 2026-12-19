/* Included by the offline qrad3 build. Sample a directional light through the
 * sky enclosure, then let the existing patch solver bounce its contribution. */
static vec3_t sunDirection, sunColor, skyMin, skyMax;
static float sunIntensity;

static void ReadSun(void)
{
    sunIntensity = FloatForKey(&entities[0], "_sunlight");
    if (sunIntensity <= 0)
        return;
    GetVectorForKey(&entities[0], "_sun_direction", sunDirection);
    GetVectorForKey(&entities[0], "_sun_color", sunColor);
    GetVectorForKey(&entities[0], "_sky_min", skyMin);
    GetVectorForKey(&entities[0], "_sky_max", skyMax);
    if (!VectorNormalize(sunDirection, sunDirection))
        Error("Invalid sun direction");
}

static void AddSunSample(vec3_t position, vec3_t normal, float weight, float *sample)
{
    float cosine, distance, limit;
    int axis;
    vec3_t endpoint;

    if (sunIntensity <= 0)
        return;
    cosine = DotProduct(normal, sunDirection);
    if (cosine <= 0)
        return;
    limit = 1000000;
    for (axis = 0; axis < 3; axis++)
    {
        if (sunDirection[axis] > 0.00001)
            distance = (skyMax[axis] - position[axis]) / sunDirection[axis];
        else if (sunDirection[axis] < -0.00001)
            distance = (skyMin[axis] - position[axis]) / sunDirection[axis];
        else
            continue;
        if (distance < limit)
            limit = distance;
    }
    if (limit <= 1)
        return;
    VectorMA(position, limit - 1, sunDirection, endpoint);
    if (!TestLine_r(0, position, endpoint))
        VectorMA(sample, sunIntensity * cosine * weight, sunColor, sample);
}
