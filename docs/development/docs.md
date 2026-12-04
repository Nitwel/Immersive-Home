# Writing Documentation

The documentation is a [VitePress](https://vitepress.dev/) site in the `docs` folder. Every page is a Markdown file: `docs/getting-started/room-setup.md` is served at `/getting-started/room-setup`.

```plaintext
docs/
├── index.md              (Quick Start, the home page)
├── getting-started/      (Guides for users)
├── home-assistant/       (Home Assistant integration)
├── vendor-integration/   (Redirect from the old Home Assistant page)
├── development/          (Guides for contributors)
├── reference/            (Generated from the code, don't edit by hand)
│   └── generator/        (The script that generates it)
├── img/                  (Diagrams, SVG)
├── public/img/           (Screenshots and photos)
└── .vitepress/
    ├── config.mts        (Site settings, top navigation)
    ├── data/sidebar.ts   (The sidebar)
    └── theme/            (Theme overrides)
```

## Running the Docs Locally

You need [Node.js](https://nodejs.org/) and [pnpm](https://pnpm.io/).

```bash
cd docs
pnpm install
pnpm dev
```

The site is served at `http://localhost:5173` and reloads when you save a page. `pnpm build` builds the site into `.vitepress/dist`, `pnpm preview` serves that build.

A new page has to be added to `.vitepress/data/sidebar.ts` to show in the sidebar. The reference's sidebar is built from the files in `reference/`, so it needs no changes.

## The Reference

The [Reference](/reference/App) is generated from the doc comments of every script in `app/lib`. Regenerate it after you change a script's doc comments, add a script or remove one:

```bash
cd docs
pnpm generate
```

It needs Godot 4.6 or newer. The script runs `godot`; if your Godot has another name or isn't on the `PATH`, set `GODOT_BIN`:

```bash
GODOT_BIN=/path/to/godot pnpm generate
```

`pnpm generate` runs `godot --headless --path ../app --doctool reference/raw --gdscript-docs res://lib`, which exports one XML file per script into `reference/raw/`. It then turns each into a Markdown page in `reference/` and removes the pages of scripts that no longer exist. Commit the generated pages: the site is built from them, without Godot.

- A script with a `class_name` gets a page with that name, like `HomeApi.md`.
- A script without one gets a page named after its path, like `lib--stores--house.md` for `lib/stores/house.gd`.
- Scripts outside `app/lib` aren't part of the reference.

Write the doc comments as [Godot documentation comments](https://docs.godotengine.org/en/stable/tutorials/scripting/gdscript/gdscript_documentation_comments.html): `##` above the `extends` line for the script, and above each member, method, signal and constant. The generator understands Godot's BBCode tags, for example `[code]`, `[b]`, `[url=…]…[/url]`, links like `[method foo]` or `[member bar]`, and class names in brackets like `[Node3D]`, which link to Godot's documentation or the class's own reference page.

```gdscript
extends Node
## Keeps the state of the house: rooms, doors and placed entities.

## Emitted when a room was added, see [method add_room].
signal room_added(name: String)
```

## Images

- **Screenshots and photos** go into `public/img/` and are linked from the site's root: `![…](/img/room-setup-rooms.webp)`.
- **Diagrams** go into `img/` as SVG and are linked the same way: `![…](/img/event-walking.svg)`. The event and interaction diagrams were drawn with [Excalidraw](https://excalidraw.com/) and exported as SVG.

Save screenshots as WebP. They are much smaller than PNG; most WebP screenshots in the docs are under 100 KB. Crop them to what the text talks about.

Write alt text that says what the picture shows, not what it is called. For example:

```markdown
![The Rooms tab with the Living Room selected on the floor plan, its name, and the Edit and Delete buttons](/img/room-setup-rooms.webp)
```

### Taking Screenshots of the App

The UI and entity galleries can take screenshots without a headset, see [Desktop Galleries](/development/testing#desktop-galleries). For example, a screenshot of one cell of the entity gallery:

```bash
godot --path app res://test/content/entities/entity_gallery.tscn -- --focus=<cell name> --size=1280x720 --screenshot=widget.png
```

`--delay=<seconds>` waits longer before the screenshot, for example until a map has loaded. The galleries save PNG; convert it to WebP before adding it, for example with `cwebp -q 85 widget.png -o widget.webp`.

The [demo mode](/getting-started/demo-mode) fills the app with a furnished apartment and made-up devices, which is a good scene for screenshots of the Map View, the widgets and the Room Setup. `demo_check.tscn` can also render the apartment as a dollhouse, see [Demo Mode](/development/testing#demo-mode). Screenshots from the headset can be taken with the Quest's own screenshot function.

## Deployment

`docs/Dockerfile` builds the site with `pnpm run build` and serves `.vitepress/dist` with Apache. The **Docs Image** workflow (`.github/workflows/docs-image.yml`) builds this image whenever something in `docs/` changes on `main`, and pushes it to Docker Hub as `nitwel/immersivehome-docs:latest` and tagged with the commit. It can also be started by hand from the Actions tab. Pull requests that change the docs only build the image, which also fails on dead links. The reference is not generated there, so make sure the committed pages are up to date.
