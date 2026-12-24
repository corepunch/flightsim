# Code and data

- Use kebab-case directories, one module and public header per `sources/` folder and `// MARK: - Name` sections.
- Keep gameplay in [games](../games/README.md), reusable systems in [plugins](../plugins/README.md) registered in `game.json`, and contracts in `sources/shared`. Foundation-only game modules use `GameImport`. The client draws through `Refresh` without SceneKit.
- Use [cvars and commands](../CONSOLE.md). Parse JSON once with typed `Shared.h` readers. Define defaults once and collect validation errors. Use `Common.h` for 2D and `simd` for 3D. Group related state and give each subsystem an owner.
