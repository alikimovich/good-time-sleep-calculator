# Alarm song replacement on iPhone (LKM-979)

## Evidence from the original TestFlight recording

At about 2.76 seconds the fourth song title and artist dim while its play
icon stays unchanged. The sheet immediately dismisses. At 3 seconds Settings
still shows the previous title, Preview and the error. On the second opening
the sixth row dims around 9.7 seconds. Its play icon becomes Stop around
11.4 seconds. The sheet stays open until about 22 seconds. The icon shows
the player was requested. It cannot confirm audible playback.

In the original code (88d1b64), Preview for a song required both a library
lookup and a readable saved WAV. Neither a failed status check nor a failed
Settings preview set the displayed error. Only the music mutation did.
The first dismissal is consistent with a row tap reaching the picker and
the replacement failing before the preference was written. The recording
cannot distinguish a second lookup failure, clip export or conversion failure,
or a missing native response. It gives no evidence that the saved song
itself failed to load.

## Check the patched build

Use a test iPhone with two unprotected local songs, no scheduled alarm and
a normal launch. Exact's agent bypasses the personal library. In Console
select the phone and filter by category `AlarmMusic`. Keep the order of
events and numeric error codes. No track metadata is needed.

1. Choose the first song. In Settings tap Preview and verify audible playback
   and “Saved clip preview started”.
2. Reopen the picker. Tap the other play icon, listen, then tap Stop.
   Expect “Library preview playing” and “Library preview stopped”, with no
   picker finish or save. Close and confirm the first title remains.
3. Reopen and tap the second title, then repeat with the first song using
   the empty space beside its artist. Each tap should dismiss, report
   “Replacing saved song: true”, save the choice and update Sound.
4. If preparation fails, capture the protection, export or conversion event
   and the saved clip readiness. Confirm the new title, reason and fallback
   tone appear. A “Library validation failed” event after a ready clip
   indicates a separate check of the saved preference.
5. Choose Chime and reopen Settings. Confirm the song and error are gone
   and Preview plays Chime.
