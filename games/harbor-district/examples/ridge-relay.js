// Optional Port Fortune contract; coordinates are [world X, world Z] metres.
// Both stops are on the ordinary approaches, not on the high deck/tunnel.
// Drive whichever route works: the North Ridge Expressway is the fast one.
[
  {
    id: "ridge-relay",
    title: "THE RIDGE RELAY",
    timeLimit: 225,
    steps: [
      {
        kind: "arrive", zone: [-788.1, -900.94], radius: 7,
        requireVehicle: true, stop: true,
        objective: "The coastal relay needs a spare battery. Stop at West Belt to collect it."
      },
      {
        kind: "arrive", zone: [828.25, -391.03], radius: 7,
        requireVehicle: true, stop: true,
        objective: "Deliver the battery to Ocean Drive. Take North Ridge and the suspension bridge, or find your own route."
      }
    ]
  }
];
