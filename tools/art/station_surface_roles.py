"""Station-only semantic roles; never bake or copy another raster for an alias.

Each row binds a station material to an existing public fallback. A third/fourth
column is only needed for a genuinely distinct, externally supplied WIP tile.
Neither this table nor the release authoring process opens a private file.
"""
SURFACES = (
    ('andromeda-wall/observation-service', 'industrial/oxide', 'walls/wall_12e.jpg', 'observation-service.jpg'),
    ('andromeda-wall/observation-accent', 'industrial/ochre', 'walls/u_pan12_or2.jpg', 'observation-accent.jpg'),
    ('andromeda-ceiling/observation-cross', 'masonry/basalt', 'walls/ubase_xpan.jpg', 'observation-ceiling.jpg'),
)
LENSES = (
    ('andromeda-lamp/observation-work', 'andromeda-lamp/work'),
    ('andromeda-lamp/observation-exterior', 'andromeda-lamp/work'),
    ('andromeda-lamp/observation-warm', 'lights/strip-amber'),
)


def lens_aliases():
    for role, base in LENSES:
        for suffix in ('', '-emit'):
            yield role + suffix, base + suffix


def add_clean_roles(registry, samplers):
    """Populate an in-progress original atlas registry, inheriting UV sampling."""
    for role, base in [(row[0], row[1]) for row in SURFACES] + list(lens_aliases()):
        if role in registry or role in samplers:
            raise ValueError(f'duplicate authored station role: {role}')
        registry[role] = registry[base]
        samplers[role] = list(samplers[base])


def native_profile_files(cold_return_files):
    """A station extension, not an expansion of the tactical game's source set."""
    roles = dict(cold_return_files)
    roles.update((role, source) for role, _, source, _ in SURFACES)
    roles.update((role, roles[base]) for role, base in lens_aliases())
    return roles


def private_registry(clean):
    """Keep samplers and aliases; only distinct WIP tiles need distinct files."""
    registry = dict(clean)
    for role, _, _, output in SURFACES:
        if role in registry:
            registry[role] = output
    return registry
