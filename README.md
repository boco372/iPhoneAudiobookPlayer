This is the audiobook player I always wanted but could never find. Inspired by the Smart Audiobook Player, only available for Android as far as I know, I wrote this to be as useful as Smart is.

- Sleep Timer, when on, _Stays On_ (other apps seem to assume that you will be asleep by the end of the sleep time, and require the timer to be set again if you're not)
- Shake the phone to reset the sleep timer to start counting again. (So it doesn't time out if you're walking, say)
- When the Sleep Timer expires, the audio Stops. press Play to continue - the Sleep Timer is _still on_, starts counting again.
- Files are stored locally on the phone. No network required to play the files already on the phone.
- Assumes the File structure is broadly 'AuthorName/BookName/<files.mp3> But tolerates AuthorName/SeriesName/BookName/<files.mp3>
- Has a 'Quiet Mode', when the smallest volume setting is still too loud (e.g., in the middle of the night), reduces the volume to 20% so as not to disturb other people

See my companion app, 'AudiobookFetcher' which allows you to browse a server somewhere, find a folder containing a book you want, thn recursively download all the files.

*Written in Xcode, just Create the project, add the files, compile and run.
