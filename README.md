# Gemini Status Bar ✦✋

A lightweight macOS menu bar application that monitors your Gemini CLI sessions and alerts you when manual intervention is required.

## Features

- **Real-time Monitoring:** Tracks the status of background Gemini sessions.
- **Visual Status Icons:**
    - ✦ **Idle/Thinking:** Shows when Gemini is working or waiting for a task.
    - ✋ **Action Required:** Clearly indicates when a tool (like `ask_user` or a shell command) is waiting for your confirmation.
- **System Notifications:** Sends macOS notifications so you don't miss a prompt while working in another window.
- **Quick Actions:** Refresh sessions, toggle notifications, and adjust refresh intervals directly from the menu bar.
- **Session History:** Quickly see which sessions recently finished.

## Screenshots

| Status | Icon | Description |
| :--- | :---: | :--- |
| **Idle** | ![Idle](assets/icon-idle.png) | App is monitoring background tasks. |
| **Thinking** | ![Thinking](assets/icon-thinking.png) | Gemini is processing a request. |
| **Action Required** | ![Action Required](assets/icon-action.png) | User input or confirmation is needed. |

### Interaction & Settings

| Session Input Required | App Settings |
| :---: | :---: |
| ![Action Required](assets/menu-action.png) | ![Settings](assets/menu-settings.png) |

## How it Works

Gemini Status Bar monitors the `~/.gemini/tmp` directory where the Gemini CLI stores session data. It parses the latest chat logs to determine if a process is "Thinking" or if it's stalled waiting for user input.

## Installation

### Prerequisites
- macOS 12.0 or later.
- Swift compiler (included with Xcode or Command Line Tools).

### Build from Source
1. Clone the repository:
   ```bash
   git clone https://github.com/yourusername/geministatus.git
   cd geministatus
   ```
2. Build the app:
   ```bash
   make build
   ```
3. (Optional) Install to your Applications folder:
   ```bash
   make install
   ```

## Usage

1. Launch `GeminiStatus.app`.
2. Grant permission for notifications when prompted.
3. The sparkle icon (✦) will appear in your menu bar.
4. When a Gemini CLI session requires input, the icon will change to a hand (✋) and a notification will be sent.

## Development

- **Build:** `make build`
- **Clean:** `make clean`
- **Logic:** The core logic resides in `gemini-status-bar/GeminiStatus.swift`.

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.
