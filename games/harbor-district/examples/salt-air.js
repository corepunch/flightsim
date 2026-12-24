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
        kind: "arrive", zone: [797.91, -235.30], radius: 1.6,
        requireVehicle: true, stop: true,
        objective: "Take the log to Garden East. Use a small car and pull into the marked curb bay by Ocean Drive. Wait for the space to clear if it is occupied."
      },
      {
        kind: "talk", target: "walker-150", place: [941, -194],
        objective: "Leave the car, use the marked crossing over Ocean Drive, and walk along the promenade to the seaward viewpoint. Speak to the relay technician to hand over the log."
      }
    ]
  }
];
