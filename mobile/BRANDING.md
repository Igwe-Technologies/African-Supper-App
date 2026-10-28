# Sankofa Connect branding

The palette is restored from `flutter_app/lib/core/theme/app_theme.dart` in the
user's three uploaded archives: `sankofa-connect-fixed-source.zip`,
`sankofa-connect-fixed-source(1).zip`, and `Sankofa_Connect_extracted.zip`.
All three specify the same values:

| Role | Hex |
| --- | --- |
| Terracotta | #E0652D |
| Dark terracotta | #B84F1F |
| Deep green | #1E7A5F |
| Gold | #E8B33D |
| Warm cream background | #FAF7F2 |
| Surface | #FFFFFF |
| Main text | #221A16 |
| Secondary text | #6E6259 |
| Danger | #CC3333 |

`lib/branding.dart` owns the theme. Dark text on terracotta buttons and dark
terracotta text on white preserve readable contrast without changing the brand
swatches. Green and gold support secondary actions and selected navigation.

`assets/branding/sankofa-connect.png` is the unchanged user-supplied
`Sankofa Connect Community Mark.png`: the Sankofa bird, community figures,
Africa silhouette, wordmark and People • Communities • Opportunities tagline.
It is bundled locally, with an accessible label; rendering it makes no remote
request. It replaces the generic identity icon on login and in the app header.
This change does not generate Android/iOS launcher or store artwork.

The planning PDFs do not specify final hexadecimal colours; the master reference
lists final logo/colours as an open decision. The uploaded source palette and
supplied logo are therefore the concrete references used for this restoration.
