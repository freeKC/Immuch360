package app.alextran.immich.background

import android.content.Context
import app.alextran.immich.tv.isTelevision

/**
 * Whether the system may start this app in the background for its background work (the check after a start of the
 * process, the periodic worker, the media observer). A television has no camera roll: with backup off, the work left
 * is the index of the device, which the app brings up to date when it opens, and a whole Flutter engine for it, every
 * hour, on the main thread of a slow box, ended in "not responding" reports. With backup on, a television does as a
 * phone. Phones, tablets and headsets: always, as upstream.
 *
 * Dart tells the state of backup on a television (backgroundWorkSwitchProvider): enable() with backup on, disable()
 * with backup off.
 */
internal fun mayWorkInBackground(ctx: Context): Boolean =
  mayWorkInBackground(television = isTelevision(ctx), turnedOff = BackgroundWorkerPreferences(ctx).isTurnedOff())

/** Pure part, unit tested. [turnedOff] is false until Dart said so: an update never stops the backup of a television */
internal fun mayWorkInBackground(television: Boolean, turnedOff: Boolean): Boolean = !(television && turnedOff)
