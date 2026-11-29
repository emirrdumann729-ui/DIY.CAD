# DIY.CAD — Release notes

Detailed feature list: [ROADMAP.md](ROADMAP.md). Usage: [README.md](README.md).

## 0.11.0
- **The AI connection can now use almost every feature of DIY.CAD** (80 commands, previously 60). Only macros, plugins, program settings and folder access stay closed to it, on purpose:
  - **Sketches:** ellipses, parabolas and text; trim, extend, offset, mirror, fillet, chamfer, move, patterns, blocks, and edges projected from the model. Several edits are made in one step, and if one fails, nothing changes.
  - **Modeling:** extrudes up to a face, the next face or a point, in two directions, as thin walls and from selected regions; revolves around a sketch line or an axis; sweeps with a guide curve; domes, raised and engraved shapes and text, also wrapped around cylinders; curves projected onto faces; inch holes; patterns in two directions, along curves, at given positions and of whole bodies; tangent planes, axes from faces, points and coordinate systems; feature order and rollback; units; mass properties with inertia; per-axis scaling and stretching of imported models.
  - **Sheet metal, weldments and surfaces:** flanges, hems, flat patterns and their DXF files, structural members with a cut list, and every surface command.
  - **Assemblies:** component patterns, exploded views and motion studies. A motion study moves a joint or component step by step, also in closed loops and with gears, can check for collisions at every step, and puts everything back.
  - **Drawings:** reading and editing existing sheets: detail, auxiliary and broken views, all dimension types with tolerances, notes, geometric tolerances, surface finish, weld and datum symbols, revisions, title block and sheet settings.
  - **Analysis and manufacturing:** static stress analysis with a color picture, draft analysis, G-code files (with warnings; nothing is sent to a machine), and configurations with a CSV table.
  - **Output:** every format that DIY.CAD can write, opening templates and drawing files, and realistic pictures with lighting, materials and decals.
- **Fixed: some letters were missing from raised or engraved text.** Shapes whose center of mass lies outside them, such as D, O and Y, were left out.
- **Fixed: CAM toolpaths could cut up to 0.25 mm into outside corners.** Rounded corners were too coarse; toolpaths are now accurate to about 0.005 mm. **If you made G-code with an older version, create it again.**
- **Fixed: CAM pockets could leave uncut material around islands.** There is now a pass around each island.
- **Safer G-code:** a part name can no longer become a machine command in the G-code file.
- **Fixed: shadows in Visualization** were blurred, faded or in the wrong place in the normal (parallel) view, and lighter than the floor or blue. They are now sharp, in the right place and dark.
- **Fixed: signs of tolerances in drawings.** A negative upper deviation was written as "+-0.02", and a positive lower deviation gave the wrong limit dimension. Check drawings with such tolerances.
- **Stress analysis reports parts that are not held firmly enough** instead of showing unusable results.

## 0.10.0
- **The AI connection can now build whole products, not just single parts** (60 commands, previously 27):
  - **Assemblies:** insert parts, sub-assemblies and standard parts (bolts, nuts, washers, pins, bearings) at an exact position and rotation, add and edit mates, and save and open assemblies. A new mate moves as little as possible: first one component, then everything with the joint values kept.
  - **Joints:** revolute, prismatic, cylindrical, ball and fixed joints with limits. Setting a joint moves everything that comes after it, for example every link of a robot arm. Joints and their limits are saved with the assembly.
  - **Checks:** overlaps and gaps between bodies or components, distances and angles, degrees of freedom, and screenshots with a section, highlighted or hidden items, zoom and any viewing angle. These screenshots do not change your view.
  - **Modeling:** sweep, loft, helix (springs), external threads, 3D paths, drafts, ribs, combining, splitting and moving bodies, fillets with a changing radius, unequal chamfers, STEP / IGES / STL import, reference planes and axes, patterns and mirrors about any axis or plane, and a choice of which bodies a feature changes.
  - **Parametric design:** link feature values and sketch dimensions to variables with equations, add sketch dimensions and relations, and move a sketch to another plane.
  - **Output:** technical drawings (views, overall dimensions, hole diameters, sections, balloons and a parts list) as PDF, DXF or SVG, parts lists as CSV, and a separate file for each body or part.
- **Names and materials for individual bodies**: mass, center of mass, inertia and parts lists use them. They are set through the AI connection, shown in Mass Properties and can be removed there.
- **Extra folders for the AI**: you can let it read other folders (Tools → AI connection). It can still only write to its work folder, and only you can add folders.
- **More feature values can use equations**, not just extrusion depth and revolve angle. They are shown in the feature panel, where you can remove them.
- **Fixed: sweeps along paths with sharp corners had the wrong shape.** The profile did not turn at the corners. Corners are now mitered.
- **Fixed: degrees of freedom in assemblies.** Moving parts in the middle of a chain (for example, the links of a robot arm) were shown as fully defined. The whole chain is now calculated together.
- **Safer CSV files**: names that a spreadsheet program could treat as a formula are written as text in the assembly parts list.

## 0.9.7
- **Fixed: the Claude desktop app did not see DIY.CAD.** Current Microsoft Store versions of Claude keep their settings in a new folder (`%LOCALAPPDATA%\Claude-Data`), but 0.9.6 only wrote to the older folders, which Claude no longer reads, and still showed *Connected*. DIY.CAD now uses the folder that Claude reads, only shows *Connected* when the entry is there, and cleans up the unused entries. **If you connected Claude with 0.9.6, click Connect again.**
- **Connecting Claude is safer:** Claude also writes this settings file while it is open. If Claude is open, DIY.CAD now waits and adds (or removes) the connection when Claude has closed, so Claude cannot overwrite it.

## 0.9.6
- **AI connection**: AI desktop apps (the Claude desktop app, the ChatGPT desktop app / Codex, Claude Code and other MCP clients) can use DIY.CAD with your own account — no API key, Python or Node needed. Turn it on and connect an app under Tools → AI connection. 27 commands: sketches, extrude, revolve, fillet, chamfer, shell, screw holes, patterns, mirror, editing dimensions, materials, variables, screenshots, undo, save and export (STL, 3MF, STEP, IGES, OBJ, GLB, HTML).
- **Safe by default**: the connection is off until you turn it on, only accepts programs on the same computer that know a random key (new at every start), and has no command that runs code or macros. Files are limited to one work folder; replaced files and unsaved parts are first copied to its Backups folder. Every change is one undo step, and a change that breaks a feature is undone automatically.
- New file next to DIY.CAD.exe: `diycad-mcp.exe`, a small MCP server (source in `mcp/`). It supports MCP versions 2024-11-05 to 2026-07-28.

## 0.9.5
- **New logo and banner**: application / installer icon (small sizes use the logo mark without text), window icon, a DIY.CAD startup splash instead of the engine logo, and the banner at the top of the README.
- **Complete translation**: the remaining ~550 interface texts (status and error messages, sketch tool messages, selection hints, drawing tool help, feature summaries, import / STL options, material, mate, hole and GD&T names, file dialog titles and filters) are now translated into English, German, Russian and Chinese. Drawing sheets (title block, view labels, BOM / revision headers, default notes) follow the UI language; Russian and Chinese sheets use English because DXF is written in code page 1254 and PDFs embed Arial without Chinese glyphs. German characters are now encoded in DXF text.

## 0.9.4
- **Export dialog**: every output format in one place — File → Export... (Ctrl+E) and the Export button on the Features, Sketch, Drawing and Assembly toolbars. 48 entries in groups (DIY.CAD, 3D solid, 3D mesh / printing / visualization, 2D drawing, image, data / package); formats that do not apply right now or cannot be written are greyed out with the reason and a recommended alternative.
- **New DIY.CAD file types**: part / assembly / drawing templates (`.dcadt`, `.dasmt`, `.ddrwt` — they open as a new untitled document), drawing file (`.ddrw`, opens on the Drawing tab), library feature part (`.dclfp`) and forming tool (`.dcftp`).
- **New export formats**: STEP AP203 / AP214 / AP242 (schema selectable), OpenCASCADE BREP, 3MF, AMF, PLY, OFF, FBX (ASCII 7.4), glTF / GLB, VRML 97, XAML 3D, IFC4, a self-contained HTML 3D viewer, Adobe Illustrator (PDF-compatible AI), PNG / JPEG / BMP / TIFF / PSD, an XML report (features, mass properties, bill of materials) and a ZIP sharing package (DIY.CAD file + STL + HTML viewer + PNG + XML). Assemblies are written with each component's placement and color.
- **German, Russian and Chinese (Simplified) UI** next to Turkish and English: full dictionaries (~1300 strings each) and the Help text; Tools → Options → General → Language or `--lang=de|ru|zh`. Chinese text uses the system's CJK font.
- Smaller: Ctrl+E shortcut; the getting-started hint points to Export; more of the UI is translated (Plugins tab and options, autosave unit, material row in the feature tree, drawing view panels, large assembly mode, FEA mesh / pick options, visualization environments, kernel status). The large assembly mode option "On" is now "Always" (it was shown as "Light" in English).
- README: screenshot gallery.

## 0.9.3
- **Protected region** for STL import: within a selected range along an axis, the protected layer of the section (e.g. the top part) and the strip inside it (e.g. center ±h) are only moved, not scaled; below the layer / at the strip edge and at the ends of the region they blend into the normal scaling (the strip has no effect outside the layer — the transform never folds). Details that mate with other parts, such as holes, slots and joints, keep their original size while the body grows around them. Layer and strip limits can vary along the axis as a profile.
- **Multi-region stretch**: `stretch` now also accepts a list of regions (separate + / − mm per region).
- For non-linear transforms (stretch, tapered growth, protection) the mesh is first cut along the transform's kink planes and then refined conformingly (no T-junctions) where the transform is not linear along an edge (`refine`, default 0.05 mm) — the mesh stays closed and large triangles are not bent.
- Import panel: protected region on / off, axis, range, blend length; the summary line shows stretch regions, tapered growth and the protected region.
- Macro `rebuild()` waits up to 15 minutes for long imports (it used to stop waiting after 2 minutes).
- Real-part test: an RC aircraft fuselage was scaled to 800 mm while the part where the wing sits (slot, holes, seating surfaces) kept its original size.

## 0.9.2
- **STL import** (binary / ASCII): in OpenCASCADE the triangles are sewn into a solid (later features, split and STEP export work), in the CSG kernel it is merged as a mesh body.
- Import transform: **per-axis scale** (X/Y/Z), scale center, translation and, for STL, **regional stretch** (a selected range along an axis stretches proportionally, everything after it shifts; entered as mm to add to the final length). Per-axis scale also works for STEP / IGES.
- **Tapered section growth** for STL: in a selected region along an axis, a linearly increasing amount of mm is added to each section (about the section center; reference profile from the ends), straight tapers stay straight — to make two parts meet at different sections.
- Macro API: `await m.export(...)` waits for the OpenCASCADE export to finish.
- `.dcad` / `.dasm` paths given after `--` on the command line are opened too.
- Real-part test: a 6-part RC aircraft fuselage (STL) was resized to 800 mm length and a 120 × 120 mm nose.

## 0.9.1 — Phase 9 (complete)
- **Background mesh processing**: processing of the model from the kernel (vertex welding, adjacency, edges, smoothed normals) runs on a WorkerThreadPool thread; longest UI freeze on a 120k-triangle model 1072 ms → 234 ms. Display normals were sped up with a compressed adjacency list. OpenCASCADE already runs in a separate process.
- **Large assemblies**: automatic level of detail for component meshes (LOD, `ImporterMesh.generate_lods`); large assembly mode (auto / off / on): edges only on the selected / hovered component.
- **Plugins**: `setup(api: PluginApi)` scripts in `plugins/` and in the user folder; command buttons on the "Plugins" tab (shortcuts / mouse gestures assignable), custom panels, model / document events; enable / disable in Options → Plugins. Samples: Quick Box, Part Info.
- **Translation**: formatted status / panel messages and the Help text in English (dictionary ~1170 strings).
- **Packaging**: Windows export preset (`export_presets.cfg`, icon `icon.ico`), `Paketle.bat` (portable build + Inno Setup 6 installer), `installer/DIYCAD.iss` (per-user install, .dcad / .dasm association, optional OpenCASCADE setup). The installed version looks for the OpenCASCADE, macro and plugin folders next to the .exe.
- `.dasm` files open from the command line (file association).

## 0.9.0 — Phase 9 (part 1)
- Auto-save, crash recovery, recent files, .bak backup on save.
- Customizable keyboard shortcuts (170+ commands), mouse gestures (8-way ring), dark / light theme, UI scale, Turkish / English UI.
- GDScript macros: run, record, macro from part, `--macro=` command line.

## 0.8.1 — Phase 8 (complete)
- Surface modeling (extruded / revolved / loft / planar / offset surface, knit, thicken, trim), linear static analysis (FEA, von Mises / displacement map), draft analysis and parting line, 2.5-axis CAM G-code, visualization (HDRI, shadows, PBR, decals), hem.

## 0.8.0 — Phase 8 (part 1)
- Sheet metal (base / edge flange, K-factor, flat pattern and DXF), weldments (profile library, miter / butt / T-joints, cut list), configurations and design table (CSV).

## 0.7.1 — Phase 7 (complete)
- Sub-assemblies, cam mate, component patterns, collision detection while dragging, assembly drawings and auto balloons, new part in assembly context.

## 0.7.0 — Phase 7
- Assembly document (.dasm), standard / advanced / mechanical mates, rigid-body solver, interference detection, exploded view, assembly bill of materials, fastener library, motion study, assembly STEP export.

## 0.6.0 — Phase 6
- Drawings: sheet and title block, standard / projected / section / detail / auxiliary / broken views, hidden-line removal (HLR), smart dimensions and model items, tolerances, GD&T, surface finish, weld symbols, BOM, revision table; PDF / SVG / DXF export.

## 0.5.x — Phase 5
- Reference geometry, extrude end conditions and thin feature, sweep and loft (with guide curves), patterns and mirror, hole wizard, dome, helix / spiral, rollback bar and feature reordering, projected curve, wrap, emboss, coordinate system.

## 0.4.x — Phase 4
- OpenCASCADE (B-rep) kernel (Python helper process), topological naming, fillet / chamfer / shell / draft / rib, multi-body, STEP / IGES import and export.

## 0.3.x — Phase 3
- Trim / extend / offset / mirror, sketch fillet / chamfer, polygon, slot, spline, text, ellipse, parabola, sketch patterns, blocks, region selection, global variables and equations, 3D sketch.

## 0.2.x — Phase 2
- Unit systems, constraint solver, smart dimension, geometric relations, definition-state colors, measure, material library and mass properties.

## 0.1.x — Phase 0–1
- UI skeleton, CAD camera, document model; sketch mode and basic tools, extrude / revolve / cut, feature tree, STL / OBJ / DXF / SVG export.
