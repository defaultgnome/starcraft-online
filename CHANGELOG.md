# Changelog

## [0.5.1](https://github.com/defaultgnome/starcraft-online/compare/v0.5.0...v0.5.1) (2026-12-16)


### Bug Fixes

* ask before a Siege Tank uses Shaped Blast or Smart Shells on a Ranged Attack ([e04c30b](https://github.com/defaultgnome/starcraft-online/commit/e04c30be7d66c18144dc46ab1c41ba8e6da56408))
* draw the Holo Decoy where it will be summoned, and summon it on a tap close to Nova ([f18cecc](https://github.com/defaultgnome/starcraft-online/commit/f18ceccdcb7032ea89ae0146a19b3edaf949877a))
* hide the Deploy and Unit info buttons while choosing where to deploy ([581dbd9](https://github.com/defaultgnome/starcraft-online/commit/581dbd93d7ab328065701bd81411b0455c2fb1e8))
* keep a Siege Tank's Reaction unspent on a target that does not need it ([cd1b8ce](https://github.com/defaultgnome/starcraft-online/commit/cd1b8ce09858efca8bfc626dea75f33005c1953b))
* play bugs from issue 89 (deploy preview, terrain drag, Holo Decoy, Siege Tank reactions, game end) ([ddc410d](https://github.com/defaultgnome/starcraft-online/commit/ddc410deaf155fe3d3e5f5cde2733e65ac19c128))
* put a model back when you cancel dragging it into terrain ([853b812](https://github.com/defaultgnome/starcraft-online/commit/853b81202168d0118623f2b23567d4fcdbdefae4)), refs [#89](https://github.com/defaultgnome/starcraft-online/issues/89)
* refuse a Faction Indicator spot in the enemy's Zone of Influence before you confirm ([a1c8869](https://github.com/defaultgnome/starcraft-online/commit/a1c8869dd3e80ff16a51bbab9de345f941a279cc))
* shade where a Unit may arrive at a Faction Indicator, and keep Deploy shading off walls and inside the table ([c094508](https://github.com/defaultgnome/starcraft-online/commit/c09450818d503636364f40b1e18f9b21c940e057))
* shade where a Unit may Deploy in green, like a move's preview ([c1120b4](https://github.com/defaultgnome/starcraft-online/commit/c1120b4b1613ee32349f11cc1b7d2ce2b952f45d))
* show a model in red while you drag it into terrain ([8160880](https://github.com/defaultgnome/starcraft-online/commit/816088080a8563176b6a3b9afa37901689498d63)), refs [#89](https://github.com/defaultgnome/starcraft-online/issues/89)
* show ability moves in red over terrain too, and only the models you moved ([efdafe6](https://github.com/defaultgnome/starcraft-online/commit/efdafe65894ca61c99a8817afccb87c1934b68ca)), refs [#89](https://github.com/defaultgnome/starcraft-online/issues/89)
* show where Nova can summon her Holo Decoy, and snap a tap there ([606cf38](https://github.com/defaultgnome/starcraft-online/commit/606cf38263b9f4b2c82a6df7b19ca22f881dd205))
* stop a half-made action from sticking on the table after the game ends ([a0e5d5f](https://github.com/defaultgnome/starcraft-online/commit/a0e5d5ffeaf3e4208f34b2d1edb32355ea749097))
* stop showing the enemy's Zone of Influence as a legal place to Deploy ([7944077](https://github.com/defaultgnome/starcraft-online/commit/79440777982cd117040935f89371293f53d50db3))

## [0.5.0](https://github.com/defaultgnome/starcraft-online/compare/v0.4.0...v0.5.0) (2026-12-14)


### Features

* choose an ability's targets before paying, and pay from the Cards tab ([8f6fd92](https://github.com/defaultgnome/starcraft-online/commit/8f6fd929d0c9f65d6aa2d3ee2f76615930fcf624))
* close ranks before a close combat attack ([4e84067](https://github.com/defaultgnome/starcraft-online/commit/4e84067f60cd419da2ff77afe3b87bb13c1b1d2e))
* delete replays a week after a game ends, keeping the final score ([4f7bcb0](https://github.com/defaultgnome/starcraft-online/commit/4f7bcb00bc64a99c6dc26db84c24fedc9c40008e))
* download a match from its replay ([8f02142](https://github.com/defaultgnome/starcraft-online/commit/8f02142cee2409925defaa5d5931e23ea20f4afb))
* end an activation from the unit's action ring ([aaf2fea](https://github.com/defaultgnome/starcraft-online/commit/aaf2fea904f27c32d93c61e8f363b70a941714a1))
* highlight the units an ability can target ([0cbf3e1](https://github.com/defaultgnome/starcraft-online/commit/0cbf3e10e46e1efd527198472168624e6346a48d))
* keep only players' orders for replays ([d20c1c3](https://github.com/defaultgnome/starcraft-online/commit/d20c1c3e18e946ca8e1a3922d37c58cc659b4a9f))
* lay draft cards out two to a row ([55cf32d](https://github.com/defaultgnome/starcraft-online/commit/55cf32d5b8b603810d1ee86dd4b2bf708b05f716))
* lock map zoom and preview all deployment zones in the map editor ([0830224](https://github.com/defaultgnome/starcraft-online/commit/08302241a87f354e3aea24ddd1d68a2154cdc7ca))
* pick casualties on the board and confirm them above the unit ([ac677ce](https://github.com/defaultgnome/starcraft-online/commit/ac677ce5bb0b7cade283aa9b5a290498a442bca5))
* place the rest of the unit by hand after an ability moves it ([6295ade](https://github.com/defaultgnome/starcraft-online/commit/6295adeb14130de5691f5bdf755820d851743ca8))
* put access points on ramps only, in the map editor and both maps ([2de4edd](https://github.com/defaultgnome/starcraft-online/commit/2de4edd8219d019c04793836a04eaec51947d466))
* remove saving, resuming and playing on after time runs out ([7ee95bd](https://github.com/defaultgnome/starcraft-online/commit/7ee95bd4c8c1f1ed1099a6e880093ff12d4c5dc2))
* remove the closed lists option so army lists are always open ([d13edd0](https://github.com/defaultgnome/starcraft-online/commit/d13edd0da5f3447e14f392b841a87234cb36123e))
* show Mission Marker Colour as its outline and its controller as the fill ([fc3d337](https://github.com/defaultgnome/starcraft-online/commit/fc3d3379947e6d04b0c92434392a29c9b2520ac9))
* show only the chosen action in the ring until it is done ([83800c6](https://github.com/defaultgnome/starcraft-online/commit/83800c6ffa33f3a5a27c4e73126f4be2cff06741))
* show the range of a deploy that sets a unit down ([09575eb](https://github.com/defaultgnome/starcraft-online/commit/09575eb92f1506826ab37675460b97b9b43c7f5c))
* show the roll a charge needs and the dice an attack rolls above each target ([79e927d](https://github.com/defaultgnome/starcraft-online/commit/79e927d5609cc61abd5ae935feda737c6fa9685f))
* show the whole base of the leading model in the movement preview ([e64cf6f](https://github.com/defaultgnome/starcraft-online/commit/e64cf6ffa16997947c57647255f53f082473dfcf))
* show where an ability can move or place a unit ([d5ae17e](https://github.com/defaultgnome/starcraft-online/commit/d5ae17ef6daa7c848fddb08d8210c12699ae9dd7))
* snap a deploy aimed out of range back to the nearest spot in range ([ec8904a](https://github.com/defaultgnome/starcraft-online/commit/ec8904a7b24a3ee48a3ac204f4172c06e7e16518))


### Bug Fixes

* draw overlapping Zones of Influence as one layer ([25f8c3b](https://github.com/defaultgnome/starcraft-online/commit/25f8c3b547cbe1130ef6f9a50f06ee73f690a507))
* lead a charge with the model that needs the lowest roll ([dc23c76](https://github.com/defaultgnome/starcraft-online/commit/dc23c762c4e700218ef7952c395a93a20003a432))
* no Colour is pre-selected when choosing yours ([240a2a5](https://github.com/defaultgnome/starcraft-online/commit/240a2a5a8c09853721797d78a8a740c082ea1230))
* offer only the orders a unit can take, and keep sieged units in place ([6c8dabd](https://github.com/defaultgnome/starcraft-online/commit/6c8dabd200c111c6479d97005c3e39747a5e5214))
* offer only the weapons a Unit can fire now ([3aa36fa](https://github.com/defaultgnome/starcraft-online/commit/3aa36fa658bc43512753ce91e889023300952536))
* shade only the spots where a model can keep coherency, not high ground it cannot link to ([07d914f](https://github.com/defaultgnome/starcraft-online/commit/07d914f8c42b251d9593818c59e152fa06c56ee9))

## [0.4.0](https://github.com/defaultgnome/starcraft-online/compare/v0.3.0...v0.4.0) (2026-12-13)


### Features

* auto coherency keeps the models you already placed ([77a7ec4](https://github.com/defaultgnome/starcraft-online/commit/77a7ec4ee27254673ffba8bac452bbac4f4c7d69))
* choose how long dice rolls stay on screen, half a second longer by default ([aca9533](https://github.com/defaultgnome/starcraft-online/commit/aca9533206f1344585a36a6da2d97444965daddf))
* choose how to deploy when there is more than one way ([ec8fbd2](https://github.com/defaultgnome/starcraft-online/commit/ec8fbd25a0702a8b6c22dec4d3b5e48a56bd52a1))
* draw map builder walls with two clicks at a fixed 0.25 inch width ([14b0512](https://github.com/defaultgnome/starcraft-online/commit/14b0512754539cf64c1afa74ff651bd2bbc59f0e))
* end your unit's turn by itself when nothing is left for it to do ([aa3b06f](https://github.com/defaultgnome/starcraft-online/commit/aa3b06f36bfa80d253450dcd45445ceb363b7051))
* float the damage a unit takes over it and mark its lost hit points or remaining shield ([1de8ee7](https://github.com/defaultgnome/starcraft-online/commit/1de8ee7e25c092ea2b447026d52608f8eeb2b255)), closes [#79](https://github.com/defaultgnome/starcraft-online/issues/79)
* head the result screen with your win, loss or draw ([5c37a7a](https://github.com/defaultgnome/starcraft-online/commit/5c37a7a0bd4029f92cb8fd2b131946c51c35e96b))
* jump back to your table from the Play tab and your lists ([7997621](https://github.com/defaultgnome/starcraft-online/commit/799762148f975f281090129610ed670029a0c4f2)), closes [#76](https://github.com/defaultgnome/starcraft-online/issues/76)
* keep map and unit colours the same under every theme, with a black table edge ([4055f61](https://github.com/defaultgnome/starcraft-online/commit/4055f61d6008bbf047de48967e520f025105c6a4))
* let a move go ahead with models out of coherency, losing them ([c50ded4](https://github.com/defaultgnome/starcraft-online/commit/c50ded46e09edb5aa613508bb81c04c6850bded1))
* name each effect when you choose the order of round effects ([b5d9c85](https://github.com/defaultgnome/starcraft-online/commit/b5d9c854649c75a8b0c684caaf2d38a6f56fa056))
* name the options when an ability asks you to choose ([9b97042](https://github.com/defaultgnome/starcraft-online/commit/9b9704255b29fc65d3802ef8d718af11c81f30bf))
* number every inch along the table when the grid is on ([4055f61](https://github.com/defaultgnome/starcraft-online/commit/4055f61d6008bbf047de48967e520f025105c6a4))
* pick an ability's target on the map, with legal areas shaded and table edges to tap ([bd09833](https://github.com/defaultgnome/starcraft-online/commit/bd098339fabeb5ba82116a06dd7e03609fbdd1e7))
* pick casualties by tapping the highlighted models on the map ([cf01ca6](https://github.com/defaultgnome/starcraft-online/commit/cf01ca6b789e83558ece841115d0191e05dd57d1))
* place the rest of a moving unit with clicks and keep it in coherency ([5e8e5dc](https://github.com/defaultgnome/starcraft-online/commit/5e8e5dc21c0763515f608e16c10f97d3d26eb525))
* play on the map, clearer dice and damage, and a score review between rounds ([ab2bd1d](https://github.com/defaultgnome/starcraft-online/commit/ab2bd1dafcb913c9b61121efdc725efe77255d78))
* play with Closed Lists, keeping each army's undeployed units hidden ([a928f94](https://github.com/defaultgnome/starcraft-online/commit/a928f94deaba2e24b8bfd7d0e2ec76712472b2b4))
* preview deployment cards and mission markers in the map builder ([ac63ba8](https://github.com/defaultgnome/starcraft-online/commit/ac63ba8a1b376913de30af83fb534d8e8c638e85))
* preview where Deep Tunnel, Psionic Transfer and Ravager Morph set a unit ([f93722b](https://github.com/defaultgnome/starcraft-online/commit/f93722b5161f73a6f80946b61b44c05c446f9f09))
* show a terrain piece's size on hover ([4055f61](https://github.com/defaultgnome/starcraft-online/commit/4055f61d6008bbf047de48967e520f025105c6a4)), closes [#75](https://github.com/defaultgnome/starcraft-online/issues/75)
* show both clocks, your side on the right and the turn bar on top ([4a3692f](https://github.com/defaultgnome/starcraft-online/commit/4a3692fa8cec8eb205de25cbcbffac1c69f95dd4))
* show both players the scoring table between rounds; play goes on when both press OK or after 30 s, with no clock running ([556b7e0](https://github.com/defaultgnome/starcraft-online/commit/556b7e0d00e9b608b1c4ecfa1226ada57e2f227b))
* show choices large and centred in player colours, with mission info and a glowing deployment preview ([117cae8](https://github.com/defaultgnome/starcraft-online/commit/117cae8550bb361bcfa099024425f830feea2ad5))
* show scoring round by round, and open it by clicking a player's points ([95b712a](https://github.com/defaultgnome/starcraft-online/commit/95b712a58725eb262625f5a6c7c386bd9b9bff29))
* show the 3" control area round mission markers with zones of influence ([4055f61](https://github.com/defaultgnome/starcraft-online/commit/4055f61d6008bbf047de48967e520f025105c6a4))
* show where any model of a unit can move ([ff31ed2](https://github.com/defaultgnome/starcraft-online/commit/ff31ed2154ad1d7652099b55098453d5a62c78d2))
* snap a blink, leap or other place move to the nearest legal spot ([f293add](https://github.com/defaultgnome/starcraft-online/commit/f293addf0bfad9b86089d6f49ea155feeaf0d889))
* snap a move to the nearest legal spot ([21db02b](https://github.com/defaultgnome/starcraft-online/commit/21db02b7111a1b13d065b366944a1fd87cc87932))
* split unit abilities from tactical cards in the action ring and ring a deploy where you place it ([5e04808](https://github.com/defaultgnome/starcraft-online/commit/5e04808dff34be7a636e79a9e5e981c940f0f4c3))
* stop dragged terrain at the battlefield edge in the map builder ([40bf34b](https://github.com/defaultgnome/starcraft-online/commit/40bf34bb8dc10afc4893a3f148c55d162209cbbd))
* watch a finished game again, step by step or played back ([ad4b70b](https://github.com/defaultgnome/starcraft-online/commit/ad4b70be8c7aac27444f3b2caebaf572543204a6)), closes [#20](https://github.com/defaultgnome/starcraft-online/issues/20)


### Bug Fixes

* a Custom table takes only cards of the chosen map's scale ([86d367f](https://github.com/defaultgnome/starcraft-online/commit/86d367ff60680eebf7e47ee99bdd6592ad255cc8))
* a Custom table takes only cards of the chosen map's scale ([a42d0be](https://github.com/defaultgnome/starcraft-online/commit/a42d0be93ac46fd29d07b07f53cd57b88ddc71b8))
* clear old dice and banners when a replay jumps, and limit replay requests ([929d729](https://github.com/defaultgnome/starcraft-online/commit/929d7293518a60a5f009bef2647491f90a5ddb16))
* count a unit's models out of the size you picked in your list ([a3aa127](https://github.com/defaultgnome/starcraft-online/commit/a3aa12745360e7d2fa35e511ab518ffa90c1f2d0))
* Custom lists keep one card scale and Custom tables offer lists that fit the map ([3d1c03f](https://github.com/defaultgnome/starcraft-online/commit/3d1c03f4ddb5b9af1d064a6db2fc6eaf1ffb98e7))
* custom tables take only lists whose cards match the map's scale ([d69f17c](https://github.com/defaultgnome/starcraft-online/commit/d69f17cdf256d1f5fd83d01f464c1d2d28a869c6))
* hide a unit's damage marker while its casualties are being picked ([a35d770](https://github.com/defaultgnome/starcraft-online/commit/a35d7706a8320f13085537aec2523d02ebdfa393))
* hide a weapon in Unit info once every remaining model has traded it ([7e5fd33](https://github.com/defaultgnome/starcraft-online/commit/7e5fd3340be958d1c585e3865d5be6fbaccbaf6f))
* keep a centred choice card only as wide as its options ([e203b44](https://github.com/defaultgnome/starcraft-online/commit/e203b4481f5f718dd631a7aeea3baed9ccfed18d))
* keep a move in hand on near-miss clicks and give it to a model that can reach ([d475fb6](https://github.com/defaultgnome/starcraft-online/commit/d475fb64f7f218210290941d2ad93881915939ad))
* keep a picked point when a second tap lands on the same spot ([25b4fee](https://github.com/defaultgnome/starcraft-online/commit/25b4feeed91b2484b02e80d5e98d4837cb5a58f7))
* keep action ring buttons clear of the turn bar on smaller screens ([4492cd1](https://github.com/defaultgnome/starcraft-online/commit/4492cd196d83589b0cf8a70f18432bc294cfc649)), closes [#75](https://github.com/defaultgnome/starcraft-online/issues/75)
* keep banners in step with play, and name the right round on each ([512929e](https://github.com/defaultgnome/starcraft-online/commit/512929ef5730cfef70d5ef0bff76709dec371513))
* keep map builder wall access points on their side when a corner is dragged ([cb5da4b](https://github.com/defaultgnome/starcraft-online/commit/cb5da4b04c3f73a875b9bc9ac614e421333f71bb))
* keep map builder walls 0.25 inch wide at the battlefield edge and when a corner is dragged ([043eb2b](https://github.com/defaultgnome/starcraft-online/commit/043eb2b9a34620b9f6e1b3212275beab7b309973))
* keep the action ring at the deploy spot while ending the activation ([368133d](https://github.com/defaultgnome/starcraft-online/commit/368133d2e942390c65c427b2acb8339831fbedb6))
* keep the move distance readable beside the action ring ([cbff241](https://github.com/defaultgnome/starcraft-online/commit/cbff241c19264554c3bd790b64031478ec59bfb6))
* keep the scoring table open until the server takes your OK, and play the next round's banners and dice after it closes ([d340b00](https://github.com/defaultgnome/starcraft-online/commit/d340b0000b6ddf65e5d09ee53007e82bdefc1c26))
* keep the turn bar level with the tools on laptop screens ([7db34cc](https://github.com/defaultgnome/starcraft-online/commit/7db34cc5bdc7fc7d42937c981e8fbfb61a6e206e)), closes [#75](https://github.com/defaultgnome/starcraft-online/issues/75)
* let attackers and spectators tap a unit while its owner picks casualties ([dd08398](https://github.com/defaultgnome/starcraft-online/commit/dd083981262ca5b834dc225cc06f7e15f6dcf170))
* let you get back to History when a game can't be replayed ([9e9e583](https://github.com/defaultgnome/starcraft-online/commit/9e9e583000e2582a5031e23135e23efaa00567ea))
* looking up a missing game no longer counts toward the export limit ([4399949](https://github.com/defaultgnome/starcraft-online/commit/4399949d19457db51866ba779e58b1f2a9811cc2))
* mixed-scale Custom lists can be repaired and no list is seated before the map is known ([78de138](https://github.com/defaultgnome/starcraft-online/commit/78de13886effb619a63e09748aff9b3943a65402))
* open the map builder in development again ([eab6236](https://github.com/defaultgnome/starcraft-online/commit/eab6236f3565b8e3296ee911e3553599ab267f31))
* outline each side panel in the colour its player chose ([110cfa8](https://github.com/defaultgnome/starcraft-online/commit/110cfa82a386b036b8e4bd48da872036597d0c11))
* place an oval base against a Faction Indicator and move a picked point on a second tap ([eaaa537](https://github.com/defaultgnome/starcraft-online/commit/eaaa537120eaac3e3615f951c393d1bd7df9f322))
* show a unit's stats and weapons with its upgrades applied in Unit info ([6052c3a](https://github.com/defaultgnome/starcraft-online/commit/6052c3ae9b6cb5de08c6ad76d6c16acef7bcefcc))
* show phase banners one at a time instead of piling them up ([8175339](https://github.com/defaultgnome/starcraft-online/commit/8175339a5753b8966cf635206c483bf15903d3d5))
* show the turn controls at the top of the board, level with the tools ([97be0a5](https://github.com/defaultgnome/starcraft-online/commit/97be0a50f897a96cf7440208c9ef7fee0b8f1dda))
* show the whole turn instruction on laptop screens ([d76ab42](https://github.com/defaultgnome/starcraft-online/commit/d76ab422da470490bc045b8b98527df3706ec761)), closes [#75](https://github.com/defaultgnome/starcraft-online/issues/75)
* sign-in limits no longer reset after many successful sign-ins or missing-game lookups ([3e0fb81](https://github.com/defaultgnome/starcraft-online/commit/3e0fb81c61675a9aad649803bd9d95a08988cba4))
* snap a charge aimed well short of its target ([bfb3dad](https://github.com/defaultgnome/starcraft-online/commit/bfb3dadaf4c42ac2a6910f5bd813689d3e0b6d6a))
* stop delaying banners and dice for spectators between rounds ([cc7a4bc](https://github.com/defaultgnome/starcraft-online/commit/cc7a4bcdb56d536955cc04ce416125d24810b2c6))
* stop offering spots a unit cannot come out at, and tell same-named units apart in the effect order ([a9e0fba](https://github.com/defaultgnome/starcraft-online/commit/a9e0fbaaa6a448f887922280e1214c440cad2907))
* unseat a list that no longer fits the table's map or limits ([879e46d](https://github.com/defaultgnome/starcraft-online/commit/879e46d5da8b523b5d9afaa08864b1cf744c86ae))
* unseat a list that sat down while the table settings changed ([df5afa7](https://github.com/defaultgnome/starcraft-online/commit/df5afa794bfcb3f6d31ebc2a9ada320b371a26c6))

## [0.3.0](https://github.com/defaultgnome/starcraft-online/compare/v0.2.0...v0.3.0) (2026-12-10)


### Features

* a Deep Tunnelling Ravager comes up anywhere in Coherency of its burrow token ([1dc203f](https://github.com/defaultgnome/starcraft-online/commit/1dc203f65982af6905a0f7bd9f96b52f8537f542))
* add the Auto-Turret, Holo Decoy, drones, Roachling, Omega Worm and Pylon cards ([8f8b4ec](https://github.com/defaultgnome/starcraft-online/commit/8f8b4ece8b917865ab57680e10cdbf0f0c82d851))
* add the Tauren Marine convention unit with Stage Dive and Black Party ([632d51f](https://github.com/defaultgnome/starcraft-online/commit/632d51f69a61dfc166145d198bc2ecc2eadda078))
* aim the Blast Template on a model and see what it covers ([8b0a1d3](https://github.com/defaultgnome/starcraft-online/commit/8b0a1d3d0f4f203a54b7c4c8a7b1b54ecb1698e8))
* announce new rounds, phases and turns with a banner ([53213a8](https://github.com/defaultgnome/starcraft-online/commit/53213a80d524e311c0a7d3dd338eb0932594306c))
* bring the issue 22 and 23 data into the game ([1d8e651](https://github.com/defaultgnome/starcraft-online/commit/1d8e65156f0043ae3079f4ec1f1576ce0df2d026))
* cast Psionic Storm and Psionic Gale ([b9bfcf5](https://github.com/defaultgnome/starcraft-online/commit/b9bfcf5714b9f2efd84de68507b287de8eabaab4))
* choose where a pushed-aside token or drone goes ([8736055](https://github.com/defaultgnome/starcraft-online/commit/873605581e81f7cf5c9886300270c5c70d2b81a6))
* confirm a choice by clicking it again ([bbcfacf](https://github.com/defaultgnome/starcraft-online/commit/bbcfacf88f8d1baa7f9ce0ca3b94b4d56edaaf16))
* drag a Unit to move it and place every Model by hand ([56f68ec](https://github.com/defaultgnome/starcraft-online/commit/56f68ecf681f50648be3ba57018276e6332822e2))
* draw oval and cross bases the way they face ([bb8e731](https://github.com/defaultgnome/starcraft-online/commit/bb8e73103e2a8cad472c15314026b5e2d67d76f5))
* fire the Siege Tank's Shock Cannon with the 5" Blast Template ([00155bc](https://github.com/defaultgnome/starcraft-online/commit/00155bc55771efe2e0a4538217e8c2271b8e6caa))
* give the battlefield the whole screen ([d13c3c3](https://github.com/defaultgnome/starcraft-online/commit/d13c3c38963f0694e248d5cd8158d6f481478197))
* give the Hydralisk its 100 x 40 mm oval base and the Raven its crossed base ([4d6d563](https://github.com/defaultgnome/starcraft-online/commit/4d6d56366e5d544cdab9ae6d1d7680dd281070c8))
* highlight Units across the board and the side panels ([f46b1e9](https://github.com/defaultgnome/starcraft-online/commit/f46b1e911657b1ab95fd9a6e9f338c7e2ebcbe94))
* Khalai and Kerrigan's Swarm can warp in a Pylon and an Omega Worm ([eebacec](https://github.com/defaultgnome/starcraft-online/commit/eebacec334f7509e6ea41f718cd17c3046decea6))
* Nova can reappear beside her Holo Decoy at the end of the round ([fed19f5](https://github.com/defaultgnome/starcraft-online/commit/fed19f50cff56cc71a8ab3d3d1dc30328fa2f466))
* pick a Unit's Action from a ring around it ([aed0600](https://github.com/defaultgnome/starcraft-online/commit/aed0600cdca4395dd162b40d7e5e2ca355dc7838))
* place and turn each Force Wall on its own ([4b17901](https://github.com/defaultgnome/starcraft-online/commit/4b179012a67f5f9c8603b8d54c01064b3572e6c1))
* Point Defense Drone takes 2 dice off an attack on a friend, then leaves ([933dc2f](https://github.com/defaultgnome/starcraft-online/commit/933dc2f563adc0b9e08e545d831d2d9978c71546))
* preview a Deployment Card on the board while drafting ([60a6002](https://github.com/defaultgnome/starcraft-online/commit/60a6002fabfa26ce2e71fd4c5baf3c153e59b9a6))
* push DISPLACEMENT tokens aside when a Leading Model ends a move on them ([cb54ce7](https://github.com/defaultgnome/starcraft-online/commit/cb54ce7ebe4715342970d41ecc423847a33405c4))
* Raven, Nova and Corpser can deploy their Auto-Turret, Holo Decoy and Roachlings ([8c93c58](https://github.com/defaultgnome/starcraft-online/commit/8c93c5814c5111d69492bffa3c6c7c5a8191c6d3))
* Raynor's Raiders and Nova Covert Ops can call in their drones ([214af13](https://github.com/defaultgnome/starcraft-online/commit/214af139cc071b2386d93818a97718865d285b8f))
* show burrowed, stimmed, sieged and infested units as "Name (status)" ([96099b7](https://github.com/defaultgnome/starcraft-online/commit/96099b7e5c3c0d752fa44cfe3aeb007918c9b8ed))
* show each side's Zone of Influence on the board ([abd2ee9](https://github.com/defaultgnome/starcraft-online/commit/abd2ee99f13ac6c32e0a7bc2e999d7ba4b7c76eb))
* slide the Blast Template over the target's base ([1971463](https://github.com/defaultgnome/starcraft-online/commit/1971463064a6e684d603bf15191023dab0c09c92))
* spread Plague with the Defiler ([c24a5ef](https://github.com/defaultgnome/starcraft-online/commit/c24a5ef3f6bb6b41a36e3c041b12f1270164fe3c))
* Structures cannot activate, hold Mission Markers or be targeted by abilities ([1c4dd76](https://github.com/defaultgnome/starcraft-online/commit/1c4dd7688e13927bec2df01dcdda1e3dcd54d4c9))
* take move, list and map checks straight from the game rules ([5dd75d4](https://github.com/defaultgnome/starcraft-online/commit/5dd75d4a92c457b59b3e64886517f9a75ed14196))
* the Auto-Turret fires Overwatch at enemies ending their activation nearby ([25668bf](https://github.com/defaultgnome/starcraft-online/commit/25668bf360746c24fcad0ead16732b3ea1fb5a6f))
* the Holo Decoy can never be engaged or charged ([35e7113](https://github.com/defaultgnome/starcraft-online/commit/35e7113367e1eb56c6858ece79d7042ca54bd961))
* the Ravager can Deep Tunnel, leaving a burrow token at its exit ([c3e0466](https://github.com/defaultgnome/starcraft-online/commit/c3e04667f47ade4a975fff7a6cb2038935a18c51))
* tidy the side panels and open Unit stats from an info button ([1458f7e](https://github.com/defaultgnome/starcraft-online/commit/1458f7ef7c9816b58b8442acfb1876dcb6d0baaf))
* turn Hydralisks, Ravens and Force Walls with keys and buttons ([493ad74](https://github.com/defaultgnome/starcraft-online/commit/493ad744cded9851d0dc11896614728990b1aa2c))
* units can end a move on a Point Defense Drone, which glides out of the way ([77d9c52](https://github.com/defaultgnome/starcraft-online/commit/77d9c52a5e63684cabc8c6d0c174207401c7785b))
* units ending a move against the Omega Worm can return to Reserves ([820724e](https://github.com/defaultgnome/starcraft-online/commit/820724eb81b9ac83a67db359d1b7e8ef02f75815))


### Bug Fixes

* always count the target Model under the Blast Template, and test Surge, pools and Storm dice ([f7d952c](https://github.com/defaultgnome/starcraft-online/commit/f7d952c769feb692329b1fc652bd0178876c2820))
* an oval base counts as Engaged across an Access Point and blocks Coherency Links along its whole length ([3865c6c](https://github.com/defaultgnome/starcraft-online/commit/3865c6c471b1f5e9cb71da26190e32ab7bad1859))
* call it Gas everywhere in the list builder ([abe3570](https://github.com/defaultgnome/starcraft-online/commit/abe3570e4d5794fd38ec20853a809582e5999d16))
* confirm before closing a table with an opponent seated ([7a954d0](https://github.com/defaultgnome/starcraft-online/commit/7a954d0f7f40bed0f55fb753d7e9ddb716d46442))
* focus the field when a settings form opens ([490efc9](https://github.com/defaultgnome/starcraft-online/commit/490efc99bde40e3c6adc507b36774a4b4e500096))
* keep selected buttons glowing on hover ([90f9843](https://github.com/defaultgnome/starcraft-online/commit/90f98437be2e12182228e0290de2464ac5ddacc7))
* keep the board cursor in step with the pointer ([5b70e1a](https://github.com/defaultgnome/starcraft-online/commit/5b70e1a33ca4efb046e7756b38ec919d656eff1c))
* keep the sign-in button busy while typing ([b5835ba](https://github.com/defaultgnome/starcraft-online/commit/b5835ba9f78e204de8537d38f8805ee645e78548))
* let the developer test board talk to the engine again ([65a366d](https://github.com/defaultgnome/starcraft-online/commit/65a366dba75f74db0ac62e56f3d40a6380cf0bf2))
* make Cmd+S, Cmd+Z and Cmd+Y work in the map editor on Mac ([e730391](https://github.com/defaultgnome/starcraft-online/commit/e730391061beb16dbbc61385bb438889b45b46ce))
* polish account settings and profile forms ([2356434](https://github.com/defaultgnome/starcraft-online/commit/23564345808ee84942cec054f69c60d83164e310))
* polish small UI details across the app ([8613ab8](https://github.com/defaultgnome/starcraft-online/commit/8613ab8cf3b0ab175677c89f79a6a5147c401031))
* polish the list builder ([576da4c](https://github.com/defaultgnome/starcraft-online/commit/576da4c0b84609f6ac6c5a11b4d443e5f08d5170))
* polish the play, history and leaderboard pages ([e179d67](https://github.com/defaultgnome/starcraft-online/commit/e179d679d3701d50890fd96c444a00461667b12c))
* remove Air slots that no unit can fill and give Cocoon no resource ([42539d7](https://github.com/defaultgnome/starcraft-online/commit/42539d79ce8e326916dc50913c0e726b34d33dd6))
* show a hand cursor and hover glow on every clickable button ([7009c08](https://github.com/defaultgnome/starcraft-online/commit/7009c0821e1b8ab5fd567827d13053e82afe1faa))
* show grab and move cursors on the game board ([f48c718](https://github.com/defaultgnome/starcraft-online/commit/f48c718bf3ce035c4c97bc9769b3560fee6c6189))
* show progress on sign-in, guest and sign-out buttons ([3ebbae6](https://github.com/defaultgnome/starcraft-online/commit/3ebbae6a2f2e02b9865bd9111724575241142b67))
* show tool cursors and in-app confirm dialogs in the map editor ([e2acd09](https://github.com/defaultgnome/starcraft-online/commit/e2acd0914c8efd33b35c4b70535ab8719f692bd8))
* show units again on the developer test board ([0c6cc5b](https://github.com/defaultgnome/starcraft-online/commit/0c6cc5b4e8c74326052dbe73d7481f4c3b2e7564))
* stop offering Charge to Units that cannot declare one ([91a5c3e](https://github.com/defaultgnome/starcraft-online/commit/91a5c3ebc915c36bc72826af243976e8f0a9178a))
* use one wording for features that are coming later ([881f191](https://github.com/defaultgnome/starcraft-online/commit/881f1917dd07fe21599ea61916db7e93ad9358cf))
* use printed token sizes so Faction Indicator, Dark Swarm, Corrosive Bile and Bile Bomb abilities work ([bc44b53](https://github.com/defaultgnome/starcraft-online/commit/bc44b53b860a3329f57574b0c8adc506b92f4b23))

## [0.2.0](https://github.com/defaultgnome/starcraft-online/compare/v0.1.0...v0.2.0) (2026-12-10)


### Features

* name each option of Orders and Broodmother on the ability menu ([d8ebcb6](https://github.com/defaultgnome/starcraft-online/commit/d8ebcb604046a5d2ea75d7ebef361d6e5030bcca))
* show dice counts on each Close Combat target ([d8ebcb6](https://github.com/defaultgnome/starcraft-online/commit/d8ebcb604046a5d2ea75d7ebef361d6e5030bcca))
* show how far a Deploy reaches and refuse a too-far spot before Confirm ([d8ebcb6](https://github.com/defaultgnome/starcraft-online/commit/d8ebcb604046a5d2ea75d7ebef361d6e5030bcca))
* split Mission VP by objective in the scoring view ([3182233](https://github.com/defaultgnome/starcraft-online/commit/31822330f6b474764b9c0022afd7beec1d00f683))
* split Mission VP by objective in the scoring view ([1683c87](https://github.com/defaultgnome/starcraft-online/commit/1683c87eacea66b66fafe4395c5da423c3060fde))
* tap the line-of-sight target to select it ([d8ebcb6](https://github.com/defaultgnome/starcraft-online/commit/d8ebcb604046a5d2ea75d7ebef361d6e5030bcca))


### Bug Fixes

* a failed account deletion no longer concedes your games ([d8ebcb6](https://github.com/defaultgnome/starcraft-online/commit/d8ebcb604046a5d2ea75d7ebef361d6e5030bcca))
* coherency pop-up says a model is removed only if no legal position exists ([d8ebcb6](https://github.com/defaultgnome/starcraft-online/commit/d8ebcb604046a5d2ea75d7ebef361d6e5030bcca))
* free the slot of an abandoned timed game and record its loss on time when it reloads ([d8ebcb6](https://github.com/defaultgnome/starcraft-online/commit/d8ebcb604046a5d2ea75d7ebef361d6e5030bcca))
* judge ability moves in the preview by the ability's own rule ([d8ebcb6](https://github.com/defaultgnome/starcraft-online/commit/d8ebcb604046a5d2ea75d7ebef361d6e5030bcca))
* keep the Leading Model and targets of a Charge after a reload ([d8ebcb6](https://github.com/defaultgnome/starcraft-online/commit/d8ebcb604046a5d2ea75d7ebef361d6e5030bcca))
* list abilities that only a card discount makes affordable ([d8ebcb6](https://github.com/defaultgnome/starcraft-online/commit/d8ebcb604046a5d2ea75d7ebef361d6e5030bcca))
* refuse playing on against a deleted account ([d8ebcb6](https://github.com/defaultgnome/starcraft-online/commit/d8ebcb604046a5d2ea75d7ebef361d6e5030bcca))
* say which Marker or destroyed Supply scored each VP in the game log ([54d1032](https://github.com/defaultgnome/starcraft-online/commit/54d10324d1bc59c22610621ac0cc45f029cfa0a7))
* show the way back to a game lost on time while play-on is open ([d8ebcb6](https://github.com/defaultgnome/starcraft-online/commit/d8ebcb604046a5d2ea75d7ebef361d6e5030bcca))

## 0.1.0 (2026-12-09)


### Features

* show the game version in the footer ([7c548f4](https://github.com/defaultgnome/starcraft-online/commit/7c548f4bc75988346f25a0d2f8954f1ab2fa2b5e))
