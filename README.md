# Inline Profession Guides

A World of Warcraft **Forever** addon that puts profession leveling guides into the game. It shows what to craft next,
where to learn each recipe, what to buy, and every guide step by step, right next to the profession window.

Covers Alchemy, Blacksmithing, Enchanting, Engineering, Leatherworking, Tailoring, Cooking and First Aid (1-300), plus
Mining, Herbalism and Skinning in the compendium.

**Recipe learned:** what's left to craft, what to craft first, and the shopping list

![Guide panel with the current recipe learned: crafts left, what to craft first, shopping list](docs/screenshots/panel-learned.jpg)

**Recipe not learned yet:** how to learn it, the nearest trainer and map links

![Guide panel with the current recipe not learned: how to learn it, nearest trainer, map links](docs/screenshots/panel-not-learned.jpg)

## Features

### What to craft next

The guide's current recipe gets a green highlight and an **"N to go"** counter in the profession window. A panel docked
to the right shows the current step:

- the recipe and how many crafts are left
- **how to learn it** when it's missing: trainer cost, the nearest trainer or vendor with distance and a `[map]`
  waypoint, quests, reputation and bind-on-pickup notes
- routes you can `[switch]` and alternative recipes you can `[use]`; your picks are saved per character
- a heads-up when you're near your skill cap and which rank to train next
- the guide's notes for the step

### Shopping list

The panel lists every material for the rest of the current rank, counting your bags and bank. It suggests whether to
craft intermediates (bolts, bars, ...) from your own materials, buy their materials and craft them, or buy them
outright, whichever is cheaper. With **Auctionator** it shows prices and an estimated total. One button turns the list
into an Auctionator shopping list.

![A guide shopping list in Auctionator](docs/screenshots/auctionator.jpg)

### Guide compendium

Every guide in one window, opened from the book tab on the profession window's right side or with `/ipg guides`. Steps
are grouped into ranks you can fold, each starting with the nearest trainer for that rank and a `[map]` waypoint; the
trainer turns green when you can learn the rank there now. Each step shows the recipe, the reagent totals,
alternatives and the guide's notes. Done steps are dimmed and the current one is highlighted.

The side tabs switch between your professions. Guides for professions you haven't learned are in the last tab,
**Other guides**: pick one from its menu and it gets a tab of its own while it's open.

![Guide compendium](docs/screenshots/compendium.jpg)

Hover a recipe to see its item, the reagents you have and how to learn it.

<img src="docs/screenshots/compendium-recipe.jpg" alt="Compendium recipe tooltip" width="301">

#### Gathering professions

Mining, Herbalism and Skinning have their own tabs:

- **Ores, Herbs or Leather** on top: every resource with the skill it needs, greyed out until you can gather it. Hover
  one to see where the guide gathers it.
- **Rank sections** like the crafting guides, each with its trainer. Every range lists what to gather and the zones for
  your faction; hover a zone for the guide's tips there.
- **Smelting route** (Mining): the guide's optional way to 175 with bought ore, folded by default.

At the trainer, the next rank and the smelting spells you still need get the same border as guide recipes.

#### Cost estimates

With **Auctionator**, every step, alternative and rank shows what it still costs: the mats you have to buy at AH and
vendor prices. Mats in your bags and bank count as free and are used up step by step along your route. Intermediates
like bolts are crafted from your own raw mats first when you know the recipe, and items an earlier step makes feed
the later ones. Hover a cost or a rank's `[materials]` for the breakdown per item.

| A rank (`[materials]`) | A step |
|---|---|
| ![What a rank still needs to buy, per item](docs/screenshots/compendium-materials.jpg) | ![What a step still needs to buy, per item](docs/screenshots/compendium-step-cost.jpg) |

### Trainers and vendors

Recipes and patterns the guide still needs get a colored border: **green** for now, **yellow** for later, **blue** for an
alternative. Their tooltips say when you'll need them. Materials still on your shopping list are marked too.

| Trainer | Vendor |
|---|---|
| ![Trainer with guide recipes marked](docs/screenshots/trainer.jpg) | ![Vendor with a guide recipe marked](docs/screenshots/vendor.jpg) |

## Commands

| Command | What it does |
|---|---|
| `/ipg` | Status of your guided professions |
| `/ipg guides [profession]` | Open the guide compendium, e.g. `/ipg guides tail` |
| `/ipg options` | Open the options |
| `/ipg reset` | Forget the routes and alternatives you picked |
| `/ipg help` | List the commands |

The options live under **Game Menu > Options > AddOns > Inline Profession Guides**. Every feature can be turned off
there.

## Optional addons

- **Auctionator**: prices, craft-or-buy advice and shopping lists
- **TomTom**: an arrow instead of the Blizzard map pin for `[map]` waypoints

Open your bank once so the shopping list can count what's in it. Open each of your profession windows once too (Mining
via Smelting), so intermediates like bars can be crafted from your own mats in the shopping list and cost estimates.

## Install

1. Download `InlineProfessionGuides-<version>.zip` from the [latest release](https://github.com/teeque87/InlineProfessionGuides/releases/latest).
2. Extract it into `World of Warcraft\_forever_\Interface\AddOns\`, so you end up with
   `AddOns\InlineProfessionGuides\InlineProfessionGuides.toc`.
3. Restart the game (or log out to the character screen) and check that the addon is enabled under **AddOns**.

## Install (development)

Link the addon folder into the game, so edits show up after `/reload`:

```powershell
New-Item -ItemType Junction -Path "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\InlineProfessionGuides" -Target "<repo>\InlineProfessionGuides"
```

New files in the TOC need a full game restart, not just `/reload`.

## Guide data

Addons can't go online, so the guide data ships pre-built in `InlineProfessionGuides/Data/*.lua`.

## Sources and credits

- Leveling routes: based on the Forever leveling guides at [wow-professions.com](https://www.wow-professions.com/forever)
- Reagents and NPC locations: [Wowhead](https://www.wowhead.com/forever) tooltips; NPC map pins from the guide's NPC pages
- Recipe sources (trainer, vendor, quest, reputation): [What's Training?](https://www.curseforge.com/wow/addons/whats-training)
  by Sveng, MIT License
