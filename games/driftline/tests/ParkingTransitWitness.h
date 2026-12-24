// Run the real visible station tug, never seed a replacement position while
// that transit is active. The independent physical collision grid is checked
// separately against each compiled BSP, and DWorld sweeps on every step.
static void ParkingTransit(DWorld *w) {
    CHECK(w.parkingTransit);
    DCraft *ship=[w craftNamed:w.trade.ledger.ship];
    float metres=0;int ticks=0;
    for(;ticks<1800&&w.parkingTransit;ticks++){
        simd_float3 before=ship.position;
        simd_quatf attitude=ship.orientation;
        [w step:1.f/60 input:(DInput){0}];
        float stride=simd_distance(before,ship.position);
        CHECK(stride<.24f);CHECK(fabsf(simd_dot(attitude.vector,ship.orientation.vector))>.9998f);
        metres+=stride;
    }
    CHECK(!w.parkingTransit&&ticks>0&&metres>1);
    printf("PASS physical station tug %.2fm / %d fixed ticks, no pose override\n",metres,ticks);
}
