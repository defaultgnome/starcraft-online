# **StarCraft TMG Online — Product & Game Design Questionnaire**

**Purpose:** settle the product and game-rules decisions the engineering work depends on before we build it. Your answers decide how the rules engine, the board and the multiplayer flow get built.

**From:** Lead engineer, **To:** Product / game lead, **How your answers will be used:** they go into our planning notes (`docs/tech/to-grill.md`, `ARCHITECTURE.md`) and become the spec for v1. Wherever you pick an option, that's what gets built.

## **Context**

We're building a web app where players build army lists and play full games of *StarCraft: Tabletop Miniature Game* against each other in the browser, with a rules engine enforcing every rule. Already decided: everything in the site document is v1; the audience is friends and the local community, maybe more later; legal/IP is out of scope; v1 ships the full, current game. You know the game and the players better than anyone, so these questions are about how the game should *feel and behave* online, not about the technology or the screen layout (those are handled separately).

## **How to answer**

Roughly 40–50 minutes. For each question, write the letter of your choice under **Answer** (e.g. `b`), or write your own answer. Where it says "pick all that apply", list several letters (e.g. `a, c, d`). Options are suggestions, not limits. "I don't know" or "you decide" is a useful answer, just say so. Questions are ordered most-important-first within each section, so if you run out of time, the top of each section matters most.

---

## **A. Scope, time and the first playtest**

### **A1. What is the first playtest we're aiming for?**

*Why this matters: this is the first finish line, and it decides what we build first.*

- **a)** Two of us, hardcoded lists, one map, no accounts  
- **b)** A few friends, real accounts and list builder, open tables only (no matchmaking)  
- **c)** The full v1 feature set, then invite people  
- **d)** Other:

**Answer: B**

### **A2. Is there a date or event we're working towards?**

- **a)** No date, ship when it's good  
- **b)** A rough target (write the month):  
- **c)** A specific event (tournament, club night, launch):

**Answer: A**

### **A3. How many hours a week can you put into this?**

**Answer: 40**

### **A4. How many people do you expect in the first 3 months?**

- **a)** Under 10  
- **b)** 10–50  
- **c)** 50–200  
- **d)** More than 200

**Answer:B**

### **A5. If v1 is running late, which features would you cut first?**

*Why this matters: "everything is v1", but this tells us what to build last.*

Order the letters from cut first to keep at all costs (e.g. `a, b, d, …`):

- **a)** Achievements  
- **b)** Player icons / unlocks  
- **c)** Matchmaking (keep open tables only)  
- **d)** Discord login  
- **e)** Replays  
- **f)** Game helpers (move highlight, auto-coherency, dice preview)  
- **g)** Closed Lists (hidden rosters)

**Answer:g is not a feature, the feature is creating lists and checking legality of them. Then: d, e, a, b,g,  f, c**

---

## **B. Game content**

### **B1. How many unique, one-off abilities are there across all the cards?**

*Why this matters: we plan to describe every unit and card as pure data the engine reads. One-off abilities that bend the rules are where that approach breaks.*

- **a)** Almost none: most abilities reuse shared keywords (PIERCE, HIDDEN, …)  
- **b)** Some: about 10–20% of abilities do something unique  
- **c)** Many: a large share of cards have their own special wording  
- **d)** Not sure

**Answer: a**

### **B2. Can you name 3–5 of the weirdest abilities or cards in the game?**

*Why this matters: we'll use these to test whether the data format can describe them. Think of abilities that change other rules, react during the opponent's turn, or create things on the board.*

**Answer: maruder’s concusive shells: when an enemy charge against a friendly unit within 8inch, that enemy gain debuff speed. Why its weird: timing during enemy turn. Also it react even when another unit is targeted.**

**Stukov’s Admiral of the infested: Target an enemy unit within 8 inch that has the “INFESTATION” status. The target Unit counts as activated is this phase and remove the “INFESTATION” status from that unit. You may target any non-unqiue with the infested combat tag that is within 8 inch of the previously targeted enemy unit. Remove the activation marker from that unit. Why its weird: it checks multiple units for condition and check range twice. Also move from allied to enemy.**

**Siege tank’s coordinated strike: Target a Friendly Non-Engaged Unit on the battlefield (Line of Sight is not required). When this Unit resolves a Ranged Attack using the Shock Cannon weapon profile this Round, it may choose to ignore the weapon's standard Range characteristic. If it does, it may target an Enemy Unit that is Within 8" of, and Visible to, a model of the selected Friendly Unit, treating that model as the acting model. why its weird: the acting unit is not the one who range is checked from**

### **B3. How often does the official content change?**

- **a)** Rarely, a few errata a year  
- **b)** Regular points/FAQ updates (every few months)  
- **c)** Frequent: new units or factions and balance passes  
- **d)** Not sure

**Answer:c every 2-3 month new unit drops. And faq points update twice a year**

### **B4. When official content changes, how fast must the site follow?**

- **a)** Within days, players will expect it  
- **b)** Within a few weeks is fine  
- **c)** Whenever we get to it

**Answer:a**

### **B5. Do we allow homebrew or custom units/cards?**

- **a)** No, official content only  
- **b)** Not in v1, maybe later  
- **c)** Yes, players can create custom content for custom tables

**Answer:a**

### **B6. Which Engagement Scales do players actually play?**

- **a)** Skirmish  
- **b)** Standard  
- **c)** Grand Offensive  
- **d)** All three must be supported in v1

**Answer:a, b. Most played is standard, but because the game is new allt play skirmish to learn**

### **B7. Who checks that the entered data matches the printed cards?**

- **a)** You (product/game lead)  
- **b)** The lead engineer, who enters it  
- **c)** Both: one enters, the other checks  
- **d)** Testers find mistakes by playing

**Answer:a, d**

---

## **C. Rules enforcement and disputes**

### **C1. When the engine gets a rule wrong in a live game, what can players do?**

*Why this matters: this is the biggest design choice in the engine. Real tables fix mistakes by talking; software can't unless we build a way.*

- **a)** Nothing: the engine is final; report the bug and play on  
- **b)** Undo: both players agree to roll back to before the last action  
- **c)** Manual override: both players agree to edit the state (move a model, add/remove a wound, change VP)  
- **d)** Undo plus manual override  
- **e)** Other:

**Answer:a, the point is to have rule enforcement without player fighting over it, if the cost is error and there nothing to do**

### **C2. Can a player take back an action before the opponent reacts?**

- **a)** Never: once confirmed, it's done  
- **b)** Moves can be taken back until any dice are rolled  
- **c)** Only with the opponent's agreement  
- **d)** Casual games allow it; ranked/matchmaking games don't

**Answer:a, after every action you need to press confirm. So if you do a move action you can take back and do another action instead, but after confirming its too late**

### **C3. When a rule is ambiguous and not covered by the FAQ, who decides how the engine handles it?**

- **a)** You decide, and we write the ruling down in a house-rules list  
- **b)** The engineer decides whatever is simplest, and you review it  
- **c)** We ask the community / official channels and wait  
- **d)** Show the ruling to players in-game ("Site ruling: …")

**Answer:b**

### **C4. How should optional reactions be offered to the opponent?**

*Why this matters: asking every time slows the game; never asking loses options. Example: "Your opponent moved into range. Use Concussive Shells?"*

- **a)** Always pause and ask, even if they'll probably say no  
- **b)** Ask only when the reaction is actually possible and affordable  
- **c)** Players set auto-decline per ability in their settings  
- **d)** Asking only if the player turned "ask me" on

**Answer:b, only ask if there is an ability that can be triggered and the resources are availible to use. No need to ask everytime as bluffing isnt a thing in open information game**

### **C5. When a player has to make a choice (e.g. which models to remove as casualties), how do we handle it?**

- **a)** Always ask the player  
- **b)** The engine picks a sensible default; the player can change it before confirming  
- **c)** The engine picks; the player can set preferences beforehand  
- **d)** It depends on the choice (list which ones must be asked):

**Answer:b, the engine choose a default based on the rules but defending player may change to anothe eligible target or confirm the default**

### **C6. Which FAQ version is used for a game that started before the FAQ update?**

- **a)** The version it started with (finish under the old rules)  
- **b)** The new version immediately  
- **c)** Doesn't matter, games are short enough

**Answer:a**

---

## **D. The board and maps**

### **D1. The site doc says units can "move through allied units". Is that how the rules work?**

*Why this matters: the rulebook talks about gaps between models and terrain by unit Size; we need to know what's really allowed.*

- **a)** Yes, units can move through friendly models freely  
- **b)** No, other units' models are obstacles like terrain (gap rules apply)  
- **c)** It depends (explain):

**Answer:b, but can move through models of the same unit**

### **D2. Where do maps come from?**

- **a)** We recreate official/tournament layouts  
- **b)** We design our own fixed maps  
- **c)** Players build maps in a map editor  
- **d)** A mix: a few fixed maps in v1, editor later

**Answer:b**

### **D3. How many maps do we need for v1?**

- **a)** 1–3  
- **b)** 4–10  
- **c)** More than 10

**Answer:a**

### **D4. Can a player measure anything at any time?**

- **a)** Yes, free measuring like at a real table  
- **b)** Only from their own units  
- **c)** Only during their own activation

**Answer:a, using the ruler tool**

### **D5. Is the board shown top-down 2D, or do players expect something more?**

- **a)** Top-down 2D is perfect  
- **b)** 2D, but with height shown somehow (shading, labels)  
- **c)** They'll expect 3D eventually

**Answer:a, elevated terrain will be drawn with a ramp.**

---

## **E. Hidden information and fairness**

### **E1. What should each player be able to see that the opponent can't?**

*Why this matters: if any information is secret, the server must hide it from the opponent's browser, which changes how we send game state.*

Pick everything that should be hidden from the opponent:

- **a)** The opponent's army list (Closed Lists)  
- **b)** Units still in reserve  
- **c)** Exact position of HIDDEN / BURROWED units  
- **d)** Tactical card choices / timings  
- **e)** Nothing, everything is public in this game  
- **f)** Other:

**Answer:e**

### **E2. Open Lists or Closed Lists by default?**

*Note: the rulebook makes Open Lists the default and lets players agree on Closed Lists.*

- **a)** Open only in v1  
- **b)** Open by default; Closed as a table option  
- **c)** Closed by default

**Answer:b**

### **E3. Should players be able to verify that the dice were fair?**

- **a)** Not needed, trust the server  
- **b)** Nice to have: show proof after the game  
- **c)** Important: players will ask

**Answer:**

### **E4. What do spectators see when they watch a game?**

- **a)** No spectators in v1  
- **b)** Everything, including hidden information (with a delay)  
- **c)** Only public information

**Answer:c, everything as there is no hidden information in the game**

---

## **F. Getting into a game**

### **F1. What can a player choose when they press "Find a match"?**

Pick all that apply:

- **a)** Engagement Scale  
- **b)** Faction  
- **c)** Open vs Closed Lists  
- **d)** Time control (clock length)  
- **e)** Casual vs ranked  
- **f)** Nothing, just find someone  
- **g)** Other:

**Answer:a, d, e,** 

### **F2. What extra options does "Open Table" (custom game) allow?**

Pick all that apply:

- **a)** Specific map  
- **b)** Specific mission / deployment (skip the draft)  
- **c)** Custom points limit  
- **d)** Password / invite only  
- **e)** House rules (e.g. allow undo)  
- **f)** No clock  
- **g)** Other:

**Answer:a, b, c, d, f, g- custom clock, saving the game state and continuing later, allow special units (like tauren marine). Custom rules disable ranked.**

### **F3. How are mission and deployment picked?**

*Note: the rulebook uses a Draft for Mission and Deployment Cards.*

- **a)** Always the rulebook Draft, done by both players in the app  
- **b)** Random  
- **c)** Table creator picks  
- **d)** Draft in matchmaking games, any of the above in custom tables

**Answer:d**

### **F4. Should games have a clock?**

- **a)** No clock  
- **b)** Chess clock per player (total time for the game)  
- **c)** Time limit per activation  
- **d)** Table option, default off  
- **e)** Table option, default on (suggest a length):

**Answer:b**

### **F5. What happens when a player's clock runs out?**

- **a)** They lose  
- **b)** Their remaining choices are auto-passed; the game continues  
- **c)** The opponent can choose: claim the win or keep playing

**Answer: They get an additional 30 seconds per activation.** 

### **F6. What happens when a player disconnects mid-game?**

- **a)** The game waits forever; they come back when they can  
- **b)** The game waits X minutes, then the opponent can claim the win (write X):  
- **c)** The game is saved and can be resumed another day

**Answer:in matchmaking b (if disconnect in first 5 minute wait x=3 minute, if disconnect is les. Than 20 min x=5, else x=8. Then second player can decide to claim the win or wait.**

### **F7. Can players pause a game and finish it another day?**

*Why this matters: tabletop games can run 2–3 hours.*

- **a)** Yes, any game, if both agree  
- **b)** Only custom tables  
- **c)** No

**Answer: any player can save current game state, and later open a lobby starting at current state. With the same player or with another player.**

### **F8. Can a player concede?**

- **a)** Yes, any time, counts as a loss  
- **b)** Yes, but only after round X  
- **c)** No concede button

**Answer:a**

### **F9. What does a player's "record" show?**

- **a)** Just wins / losses  
- **b)** Wins / losses per faction  
- **c)** A rating (like chess Elo)  
- **d)** Rating, but only for matchmaking games

**Answer:a,b,d**

### **F10. Do players need in-game chat?**

- **a)** No, they'll use Discord  
- **b)** Quick preset messages only ("Good game", "Thinking…", "Back in 5")  
- **c)** Free text chat  
- **d)** Free text with a report/mute button

**Answer:d**

### **F11. Can a player edit their list after joining a table?**

- **a)** Yes, until both players confirm  
- **b)** No, it's locked once submitted  
- **c)** Only within the same points/faction

**Answer:a**

---

## **G. Accounts, achievements and replays**

### **G1. How do players sign up?**

- **a)** Username \+ password only  
- **b)** Username \+ password \+ email (needed for password reset)  
- **c)** Discord only  
- **d)** Username/password or Discord, either works

**Answer:b or discord** 

### **G2. If someone forgets their password, how do they get back in?**

- **a)** Reset link by email  
- **b)** Log in with Discord instead  
- **c)** Ask an admin  
- **d)** Not handled in v1

**Answer:a,b**

### **G3. List the achievements you want in v1.**

*Example ideas: "Win a game with each faction", "Score 10 VP in one round", "Win without losing a unit", "Play 50 games". Write as many as you like; mark which unlock an icon.*

**Answer: every achievement has three rank, bronze silver, gold. Then it counts but doesnt award another achievement, only games in ranked mode count.**

**“Faction name master“win (5,10,50) games with a subfaction. Awarding a profile icon matching the subfavtion at 10 wins. If won 3 feom different faction 10 get the random logo icon. Eg win 10 games with terran armed force,** 

**“Eyes on the prize” Win (1,3,5) games by scoring more victory point than your opponent from mission but less from destroyed supply**

**“Cold is the void” win (1 only gold rank for this badge ) match without having any unit on the battlefield or in reserve at the end of the game.**

**Rest will be added later**

### **G4. How many player icons, and where do they come from?**

- **a)** A small set (5–10) we make ourselves  
- **b)** A larger set (20+)  
- **c)** One per unit / faction  
- **d)** Not decided

**Answer: b, i will make them myself**

### **G5. Who can watch a replay?**

- **a)** Only the two players  
- **b)** Anyone with the link  
- **c)** Anyone, and replays are listed on profiles

**Answer:c**

### **G6. Can players delete their account and their data?**

- **a)** Yes: delete everything, games show "deleted player"  
- **b)** Yes, but finished games stay as they were  
- **c)** Not in v1

**Answer:b**

### **G7. Do we need admin / moderation tools in v1?**

Pick all that apply:

- **a)** Ban / suspend a user  
- **b)** Rename a user  
- **c)** Fix or void a game result  
- **d)** Nothing, we'll handle it by hand in the database

**Answer:d**

---

## **Anything else?**

Anything we didn't ask that we should know? Features players will expect, things from other online tabletop games you love or hate, or worries you have about the project.

**Answer:**

