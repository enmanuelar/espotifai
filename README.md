# Espotifai

Espotifai is a terminal player for Spotify. Choose music in the Spotify app, select **Espotifai** as the playback device, then use the keyboard to control playback and browse the queue. [Spotify Soloist](https://github.com/spotify/soloist) plays the audio on the computer running Espotifai.

![Espotifai showing playback progress, volume, the upcoming queue, and keyboard shortcuts with sample tracks](docs/espotifai.png)

## What you need

- A Spotify Premium account for initial Soloist setup and a [Spotify for Developers](https://developer.spotify.com/) account to download Soloist and get a device API key. Once set up, both Free and Premium users can connect.
- A computer that supports Soloist. These instructions cover Apple Silicon Macs running macOS 13 or later and Linux systems with PipeWire or PulseAudio.
- Git, Ruby 3.3 or newer, and Bundler. The project was tested with Ruby 4.0 and Bundler 4.1.0.
- A UTF-8 terminal. Use at least 30 columns by 10 rows. At 80 × 24 you can see the artwork and all main shortcuts. At 100 columns the queue also shows albums.

## First-time setup

### 1. Install the Ruby dependencies

```sh
git clone https://github.com/enmanuelar/espotifai.git
cd espotifai
ruby --version
gem install bundler -v 4.1.0
bundle install
```

If you already have a checkout, start in the directory containing `Gemfile` and `main.rb`. Run the remaining commands from that directory.

### 2. Install Spotify Soloist

Follow Spotify’s [Soloist getting started guide](https://developer.spotify.com/documentation/soloist/tutorials/getting-started) to obtain a device API key and download the executable for your operating system and CPU. Extract the download if needed.

Place the executable **one directory above** the checkout and name it `soloist`. Espotifai launches it automatically using the relative path `../soloist`.

```text
music/
├── soloist
└── espotifai/          ← run commands here
    ├── Gemfile
    ├── main.rb
    └── ...
```

Give the binary permission to run and check its location.

```sh
chmod +x ../soloist
ls -l ../soloist
```

### 3. Set the API key and start Espotifai

In Bash or Zsh, run the following commands. Paste your **Soloist device API key** when prompted and press Enter. The input stays hidden and the key stays out of shell history.

```sh
printf 'Paste your Soloist API key and press Enter '
read -rs SOLOIST_API_KEY
printf '\n'
export SOLOIST_API_KEY
```

Start the player in the same terminal.

```sh
bundle exec ruby main.rb
```

The environment variable lasts for this shell session. In a new terminal, set it again before launching. Espotifai reads the environment directly and does not load a `.env` file. Keep your key out of the repository. The launcher passes the key to Soloist as a command-line argument, so take care when sharing process listings.

### 4. Start listening

1. Open Spotify on your phone or computer and play a track. For the first connection, use the same local network as the computer running Espotifai.
2. Open the **Connect to a device** menu and choose **Espotifai**.
3. Check that the track title and playback progress appear in the terminal. Press **Space** to pause or resume.

Use Spotify to search the catalog, pick a playlist, or add tracks to the queue. **Up next** shows up to 20 upcoming tracks. Press `j` or `k` to move the highlight without interrupting playback. Press **Enter** to play the highlighted track immediately. Espotifai sends its Spotify URI to Soloist, which may change what plays next.

### Search the queue

Press `/` and type part of a song title or artist name. For example, `/frank` finds songs by Frank Ocean. Espotifai searches the loaded queue as you type, ignores case, and keeps the tracks in order.

Press `Enter` to confirm a match without playing it. Use `n` and `N` to jump to the next and previous matches, wrapping around at either end. Press `Enter` again to play the highlighted track and exit search.

While typing, `Esc` cancels the search and restores your original selection. After confirmation, `Esc` clears the search and keeps the current selection. Once you exit search, `n` skips to the next track again.

## Keyboard shortcuts

| Key | Action |
| --- | --- |
| `Space` | Play or pause |
| `s` | Pause |
| `p` / `n` | Previous / next track |
| `h` / `l` or `←` / `→` | Seek backward / forward 10 seconds when the duration is known |
| `↑` / `↓` or `+` / `-` | Raise / lower volume by 5 percentage points |
| `m` | Mute or restore volume |
| `j` / `k` | Highlight the next / previous queued track |
| `/` | Search the queue by title or artist |
| `n` / `N` | Jump to the next / previous match after confirming a search |
| `Enter` | Confirm a search while typing, otherwise play the highlighted track |
| `Home` / `End` | Highlight the first / last queued track |
| `Shift+L` | Show or hide the live Soloist log |
| `?` | Open or close keyboard help |
| `Esc` | Cancel or clear search, or close help or logs |
| `q` or `Ctrl+C` | Stop playback and quit Espotifai. While typing a search, use `Ctrl+C` to quit. |

Close help or logs before using playback shortcuts. Quitting sends a stop command when connected. The Soloist process can remain running after the terminal interface closes.

### View logs

Press `Shift+L` from the player to follow `soloist.log` while music continues playing. The viewer shows up to 200 recent lines from the last 64 KiB of Soloist's output and errors. You can also open it after a disconnect.

Use `k` or `↑` to scroll back and pause live updates. Use `j` or `↓` to scroll forward. `Home` jumps to the oldest loaded entry and `End` resumes live updates. Press `Shift+L` or `Esc` to return to the player. Lowercase `l` still seeks forward in the player.

## Troubleshooting

Espotifai starts Soloist on `127.0.0.1:9090` and waits up to 10 seconds for it to accept connections. Check the latest startup log **before restarting**, since each launch overwrites it.

```sh
tail -n 40 soloist.log
```

| Symptom | What to check |
| --- | --- |
| `key not found: "SOLOIST_API_KEY"` | Set and export the key in the same shell that runs `bundle exec ruby main.rb`. |
| `No such file or directory` or `Permission denied` for Soloist | Run `pwd` and `ls -l ../soloist`. Check the folder layout, filename, and executable permission. |
| `Soloist startup timed out` or another session is running | Check `soloist.log` for the cause. Close any previous Soloist instance using the same data directory and confirm port 9090 is free before restarting. |
| Espotifai is missing from Spotify’s device list | Check the device key and Soloist startup log. Confirm both devices are on the same network and local network access is enabled for Spotify. |
| `INACTIVE` or `DISCONNECTED` | For `INACTIVE`, select Espotifai again in Spotify. For `DISCONNECTED`, check the log, quit with `q`, and restart the player. |
| `bundle install` fails while compiling native extensions | Check your Ruby version and install the Ruby development headers and a C compiler. Building `ratatui_ruby` from source also needs Rust, Cargo, and libclang. |

Git ignores `soloist.log`. Review it before sharing, since it can contain local paths and listening history.

## Run the tests

After installing the Ruby dependencies, run the tests without a Spotify account, API key, or Soloist executable.

```sh
bundle exec ruby test/player_test.rb
```

The tests simulate playback events and keyboard input in a virtual terminal. They cover playback timing, queue scrolling and search, log viewing, resizing, shortcuts, and connection states.
