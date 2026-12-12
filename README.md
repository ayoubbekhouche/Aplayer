# bynBuild-Aplayer

## YouTube downloader (self-hosted)

Aplayer keeps its native Android DownloadManager for all downloads. YouTube links use the companion service in [`server/`](server/), which prepares an MP3 or MP4 file; the app then queues that file through the existing download engine. The existing purple theme and player screens are unchanged.

To enable YouTube downloads, deploy the Docker service described in [`server/README.md`](server/README.md), place it behind HTTPS, and enter its base URL and API key from the downloader settings inside Aplayer. The service is not hosted by this repository and YouTube downloads will remain unavailable until you deploy it. Only download content you own or are authorized to save.

## Red Glass update (1.3.0)

- New red glass interface for the song list and the full player screen
  (glass pill header, glass song cards, glass control boxes, big red
  play button, labelled action cards: favourites / sleep timer / speed / volume).
- Every button is wired to a real function; no placeholder buttons were added.
- Performance: all `BackdropFilter` blur passes were removed. The glass look
  is now a translucent red gradient + bright rim + one soft shadow, which is
  far cheaper on weak GPUs. Lists use a fixed `itemExtent` and a bounded
  `cacheExtent`, and artwork is decoded at 2x display size instead of 3x.
- App icon recoloured to red glass and reduced to 512px.
- Playback, favourites, recent/most-played, artists, search, sorting,
  sleep timer, speed, volume and the downloader are unchanged in behaviour.
