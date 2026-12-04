# Getting Started

Thanks for your interest in contributing to the project! This guide will help you get started with the development environment and the project structure.

## Prerequisites

In order to contribute to this project, you need to have [Godot 4.7.x](https://godotengine.org/download/archive/) (the project is built with 4.7.2) installed on your computer.

[Git](https://git-scm.com/) and [Git-LFS](https://git-lfs.com/) is also required to clone the repository and download the large binary files.

## Local Development

1. Clone the repository from GitHub:

```bash
git clone https://github.com/Nitwel/Immersive-Home.git
```

2. Open the project in your Editor of choice. We recommend using [Visual Studio Code](https://code.visualstudio.com/) with the [Godot Tools](https://marketplace.visualstudio.com/items?itemName=geequlim.godot-tools) extension.

3. Open Godot and import the project by selecting the `project.godot` file in the root of the repository.

::: warning
Development is currently **only supported on Windows and Linux**. If you are using a Mac, the project might not work correctly due to the `godot-cdt` addon only having binaries for Windows and Linux.
:::

## Fundamentals

Communication with the Smart Home Environment is done using the HomeApi global. Each environment is made up of devices and entities. A device is a collection of different entities and entities can represent many different things in a smart home. For example, the entity `light.smart_lamp_1` would control the kitchen lamp while `sensor.smart_lamp_1_temperature` would show the current temperature of the lamp.

### File Structure

```plaintext
.
├── app/               (Main Godot Project)
│   ├── addons             (All installed Godot Addons are saved here)
│   ├── assets             (Files like logos or assets that are shared across scenes)
│   ├── content/           (Main files of the project)
│   │   ├── entities       (Entities that can be placed into the room)
│   │   ├── functions      (Generic functions that can be used in scenes)
│   │   ├── system         (Controllers, house, keyboard, Map View and other systems)
│   │   └── ui             (User Interface Scenes and related files)
│   ├── lib/               (Shared code)
│   │   ├── globals        (Globally running scripts)
│   │   ├── home_apis      (Code that communicates with the smart home environment)
│   │   ├── stores         (Stores that hold the state of the app)
│   │   └── utils          (Utility functions)
│   └── test/              (UI and entity galleries and other test scenes)
├── custom_components/ (Home Assistant Integration, listed in the Marketplace)
│   └── immersive_home     (Integration code and the floor plan dashboard cards)
└── docs/              (Documentation)
    ├── development        (Development related documentation)
    ├── getting-started    (Getting started guides)
    ├── home-assistant     (Home Assistant integration guides)
    └── vendor-integration (Redirect from the old Home Assistant page)
```

### Scene Structure

When the app starts, the globals (autoloads) and `main.tscn` are loaded. `main.tscn` is the main scene of the app and is responsible for loading the other scenes.

```plaintext
root
├── App            (Shortcuts to Main, House, Menu, the camera and the controllers)
├── HomeApi        (Talks to the smart home environment, see Home API)
├── Store          (The app's persistent state: settings, house and devices)
├── EventSystem    (Global event system, see Event System)
├── Request        (Shared HTTP requests)
├── TouchManager   (Finger touch detection, see Interaction System)
├── TextLegibility (Keeps text readable at any distance)
├── ProcessTools   (Throttling calls and waiting for signals with a timeout)
├── QrScanner      (QR code scanning on Meta Quest)
└── Main           (Main scene)
    ├── XROrigin3D (Camera, controllers and hands)
    ├── House      (Rooms, doors and placed widgets)
    ├── Miniature  (The Map View)
    ├── Menu
    ├── Onboarding
    └── Keyboard   (Virtual keyboard)
```

`App.house`, `App.menu`, `App.camera` and so on reach these nodes from anywhere.

### Code Reference and Documentation

Static code reference can be found in the Reference section of the documentation at the top right. It is exported from Godot and contains all available scripts from the `/lib` folder.

The documentation is written in Markdown and can be found in the `docs` folder of the repository.

### Physics layers

1. **Entitites**: Used for interaction with entities in the room.
2. **Interface**: Used for interaction with the UI.
3. **Touch**: Used for touch based interactions.
4. **Physics**: Used for physics interactions.
5. **Room**: Used for interaction with the room.
6. **Finger Solid**: Solid parts of widgets, like a knob, that fingertips can't go into (`lib/utils/touch/finger_collision.gd`).