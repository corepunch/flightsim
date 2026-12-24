// Final value is the quest array. Coordinates are [world X, world Z] in metres.
const east = [-30, -117];
const start = [-67, -115.3];
const stop = (objective, zone, radius) => ({
  kind: "arrive", objective, zone, radius, requireVehicle: true, stop: true
});

[
  {
    id: "market",
    title: "MARKET PORTRAIT",
    steps: [
      { kind: "drive", target: "parked-0", objective: "Get in the parked car." },
      stop("Drive east on Market and stop.", east, 6),
      { kind: "photo", target: "walker-150", objective: "Step out and take a photo of the marked pedestrian." },
      stop("Drive back to the start and stop.", start, 6),
      { kind: "talk", target: "walker-125", objective: "Step out and show the photo to the marked pedestrian." }
    ]
  }
];
