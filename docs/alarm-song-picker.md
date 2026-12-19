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

The error beside “In the Morning” most likely concerned the attempted
replacement. The picker filters out items already marked as protected or
cloud-only, so check for a failed export or conversion even if the library
preview plays. The library may also report protection or a changed download
state after listing. The old error did not distinguish these cases.

## Still to verify on TestFlight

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
4. Repeat with the replacement that previously failed. Look for “Picker
   finished with selection: true” followed by “Saved picker choice”.
   An export failure can recover on the second preset. Check the final
   “Clip ready” value. If false, record the preparation failure and confirm
   the new title, reason and fallback tone appear. A “Library validation
   failed” event after a ready clip indicates a separate check of the saved
   preference. If a fallback is shown, set a test alarm for the next
   available wake-up time, confirm the scheduled tone matches and listen
   for it when the alarm fires.
5. Choose Chime and reopen Settings. Confirm the song and error are gone
   and Preview plays Chime.
