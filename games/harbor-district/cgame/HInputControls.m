#import "Harbor.h"

// Translate hardware intent exactly once for the native mode. The game
// interprets contextual actions (e.g. photo/shutter) in its current state.
HarborInput HInputFromControls(ControlState controls, InputAction actions, BOOL *wasFiring) {
    simd_float2 move = {controls.leftX, controls.leftY};
    simd_float2 look = {controls.rightX, controls.rightY};
#if TARGET_OS_OSX
    if (!controls.controllerAvailable) look = 0;
#endif
    float gas = fmaxf(0, move.y), brake = fmaxf(0, -move.y);
    if (controls.triggersAvailable) {
        gas = controls.rightTrigger;
        brake = controls.leftTrigger;
    }
    BOOL keyboardMouse = !controls.controllerAvailable;
    BOOL interact = keyboardMouse ? (actions & InputActionConfirm) != 0 : (controls.buttonEdges & InputButtonEdgeA) != 0;
    BOOL photo = keyboardMouse ? (actions & InputActionTarget) != 0 : (controls.buttonEdges & InputButtonEdgeY) != 0;
    BOOL space = (actions & InputActionSpace) != 0;
    BOOL shutter = space || (controls.buttonEdges & InputButtonEdgeX) != 0 ||
        (keyboardMouse && controls.fire && !*wasFiring);
    *wasFiring = keyboardMouse && controls.fire;
    return (HarborInput){
        .move=move,.look=look,.gas=gas,.brake=brake,
        .lookDelta={controls.mouseLookX*.004f,controls.mouseLookY*.0032f},
        .interact=interact,.togglePhoto=photo,.shutter=shutter,
        .jump=space || (controls.buttonEdges & InputButtonEdgeB) != 0
    };
}

BOOL HInputToggleMap(ControlState controls, InputAction actions, BOOL open) {
    // Virtual controller B also emits Back in play; Harbor B jumps. Only
    // when the map is open does B cancel. Menu/Options and R1 toggle it.
    return ((actions&InputActionBack)&&(open||!(controls.buttonEdges&InputButtonEdgeB)))||
        (controls.buttonEdges&InputButtonEdgeRightShoulder)||(open&&(controls.buttonEdges&InputButtonEdgeB));
}
