// Port Fortune optional original errand, no campaign or asset changes.
// The yard is real #81 geometry; the final viewpoint is real #89 footway.
// Player chooses the route and vehicle. No timer, no scripted teleport.
[
  {
    id: "salt-air",
    title: "SALT AIR",
    steps: [
      {
        kind: "arrive", zone: [-818, 672], radius: 4.5,
        requireVehicle: true, stop: true,
        objective: "The night foreman left a sealed maintenance log at the West Belt freight yard. Pull through the gate and stop just inside."
      },
      {
        kind: "arrive", zone: [828.25, -391.03], radius: 7,
        requireVehicle: true, stop: true,
        objective: "Take the log to Ocean Drive. Park near the waterfront; the relay technician is waiting by the sea."
      },
      {
        kind: "talk", target: "walker-150", place: [941, -194],
        objective: "Leave the car and walk along the promenade to the seaward viewpoint. Speak to the relay technician to hand over the log."
      }
    ]
  }
];
