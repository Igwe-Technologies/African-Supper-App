# Echo community and staff dashboard

Use **Community → Create an Echo** to publish an Echo or a Status update. An Echo
can contain text and up to six attachments, including up to one video. Status takes one photo or video and
expires from viewers after 24 hours. Photos are decoded and re-encoded on the
server. Videos accept MP4/MOV, a 24 MB input limit and an edited clip of up to 90
seconds. The server removes source metadata, creates a cover and stores both
files in the private media bucket.

A Status defaults to My contacts. The author can choose a subset of those
contacts. Echoes start at Only me, and the author can choose Contacts,
Followers, or Everyone on Echo. Blocks override all audiences.
Sharing creates a link. A ReEcho references the original and cannot expand its
audience. A recipient opens the link in the signed-in Android app. A browser
without an authorized application session shows a generic app landing page.

An interrupted publish can be retried from the same composer. Already staged
uploads are reused and a publish key prevents duplicate Echoes after a lost
response. The draft stays on the open composer screen across connection
failures. On native devices, save an Echo Draft to return to it later.

## Staff web dashboard

Open `/staff/` on the Django site's HTTPS hostname after deploying this branch.
Sign in with the email or phone and password of your Echo account. A staff account
with the community analytics permission can see aggregate activity and public Echo metrics.
Staff with the moderation view permission can open the
report queue and its case evidence. Review actions require the change permission
and takedowns additionally require a reported-content takedown permission or change permission for the item type. Saving a
resolution requires a reason. Case access and decisions are recorded in the audit
log. A reported direct message contributes only its own submitted text and type.

Views and shares are counted once per viewer, Echo and day. Opening the details of a photo or
text Echo and playing a video contribute to the view count. Watch time
uses the longest observed playback per viewer, Echo and day, bounded by the clip
length. Echo events are first-party and client-reported. They support insights
only and are not payout calculations. The dashboard reports community visitors
rather than claiming all app activity is measured.

## Operations

Use the same private media storage required by chat attachments. Run
`python manage.py prune_community` periodically where a scheduler is available.
It removes unclaimed uploads after a day, stories 30 days after expiry, aged
analytics rows and resolved report evidence after 90 days. Media attached to
deleted content is removed after the database deletion commits. Uploads left for
the current user past 24 hours are also cleared when that user uploads again.
Deployment does not provide a new scheduler.

On two devices, confirm that the camera, gallery, photo albums, video trim and
cover, playback, slow-network publish retry, link handoff to the signed-in app,
and private status replies work with the deployed API. Test the web dashboard
with the owner, a moderator, and an ordinary account. Check that ReEchoes and old
media URLs lose access when the original audience changes or moderation hides it.
