// Real layered checkpoint: Summit street is about 34.10 m high here,
// but North Ridge's tunnel floor is at 15.02 m. A car on the street above
// must not collect the checkpoint. Drive through; never stop in the tunnel.
[
  {
    id: "tunnel-checkpoint",
    title: "RIDGE TUNNEL CHECKPOINT",
    steps: [{
      kind: "arrive", objective: "Drive through the North Ridge tunnel checkpoint.",
      zone: [-120, -968], radius: 7, requireVehicle: true,
      layer: "deck", elevation: 15.02, heightTolerance: 1.25
    }]
  }
];
