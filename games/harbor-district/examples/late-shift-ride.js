// Original optional local passenger ride. Uses the existing Port Fortune
// starting Bahia and reserved pedestrian 150 (not a stock story contact).
[
  {
    id: "late-shift-ride",
    title: "LATE SHIFT RIDE",
    steps: [
      {
        kind: "talk", target: "walker-150", place: [-60.205, -112],
        showPrompt: "always",
        objective: "A shop worker is heading home after a late shift. Speak to the passenger on Market Street."
      },
      {
        kind: "drive", target: "parked-0", showPrompt: "always",
        objective: "Get into the parked Bahia by Market Street."
      },
      {
        kind: "arrive", zone: [-60, -115.3], radius: 1.6,
        requireCar: "parked-0", requireVehicle: true, stop: true,
        boardOnComplete: "walker-150", pickupAt: [-60.205, -112], showPrompt: "always",
        objective: "Pull into the free Market curb slot and stop beside the passenger."
      },
      {
        kind: "arrive", zone: [39.69, -235.3], radius: 1.6,
        requireCar: "parked-0", requireVehicle: true, stop: true,
        requirePassenger: "walker-150", dropOnComplete: "walker-150",
        dropAt: [39.577, -232], showPrompt: "always",
        objective: "Drive via Arcade to Garden Street. Stop in the marked curb slot to drop the passenger onto the sidewalk."
      }
    ]
  }
];
