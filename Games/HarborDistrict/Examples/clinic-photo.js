// Final value is the quest array. Coordinates are [world X, world Z] in metres.
const clinic = [50.5, -88];
const luigis = [41, -45];
const stop = (objective, zone, radius) => ({
  kind: "arrive", objective, zone, radius, requireVehicle: true, stop: true
});

[
  {
    id: "clinic-photo",
    title: "THE CLINIC PORTRAIT",
    steps: [
      { kind: "drive", target: "kuruma", objective: "Get in the Kuruma." },
      stop("Drive to the clinic and stop.", clinic, 6),
      { kind: "photo", target: "misty", objective: "Step out and take a photo of Misty." },
      stop("Drive to Luigi’s club and stop.", luigis, 6),
      { kind: "talk", target: "luigi", objective: "Step out and show Luigi the photo." }
    ]
  }
];
