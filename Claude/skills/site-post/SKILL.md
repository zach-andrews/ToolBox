---
name: site-post
description: Publish a recipe or blog post to the user's personal website (zachjandrews.com, repo zach-andrews/personal-site). Use when the user pastes a recipe, or gives a topic and notes for a blog post, and wants it on their site. Formats it like the existing posts, finds a featured image, commits and pushes, which deploys the site.
---

# Site post

The site is Hugo with the PaperMod theme. Netlify builds and deploys it on every push to `master`, so **the push is the publish**. The user has asked for this skill to push without a separate confirmation.

- Repo: `~/repos/personal-site` (`https://github.com/zach-andrews/personal-site.git`). Clone it there if it's missing; otherwise `git -C ~/repos/personal-site pull --ff-only` first. If the pull fails or `git status` is dirty, stop and tell the user.
- Live site: `https://www.zachjandrews.com/`. Recipes are at `/recipe/<slug>/`, blog posts at `/post/<slug>/`.

## Layout

Each post is a page bundle:

```
content/recipe/<slug>/index.md            # recipes
content/post/<slug>/index.md              # blog posts
content/<section>/<slug>/featured-image.jpg   (or .png)
```

- `<slug>`: short, lowercase, hyphenated, e.g. `espresso-old-fashioned`. Check that the folder doesn't already exist; if it does, ask whether to update that post or pick another slug.
- Never touch `public/` (stale build output, Netlify rebuilds it), `themes/`, `config.toml`, or the `a-post-template` folders.
- Before writing, read the two or three newest posts in the same section (`git log --format= --name-only -- content/<section> | head`) and match them. The formats below are taken from them; the newest posts win over this file if they differ.

## Front matter

Both sections use the same front matter. The image extension must match the real file in both places.

```yaml
---
title: "Espresso Old Fashioned"
date: 2026-11-22T12:00:00-07:00
draft: false
page:
    theme: "wide"
cover:
  image: "featured-image.jpg"
description: "One sentence, used as the summary on the list page."

resources:
- name: "featured-image"
  src: "featured-image.jpg"

tags: ["Recipes", "Cocktails", "Drinks"]
---
```

- `date`: now, in Mountain time: `TZ=America/Denver date +%Y-%m-%dT%H:%M:%S%:z`. **Never a future date**: Hugo doesn't publish future-dated pages, so the post would silently not appear.
- `draft: false`, or it won't publish.
- Recipe tags: always `"Recipes"` first, then reuse existing tags where they fit (`Dinner`, `Breakfast`, `Lunch`, `Dessert`, `Appetizer`, `Side Dish`, `Salad`, `Sauces`, `Wings`, `Drinks`, `Cocktails`, `High Protein`, `Traeger`, `ButBetter` for copycat restaurant recipes). List current ones with `grep -h '^tags:' content/*/*/index.md | sort | uniq -c`.
- Blog posts also have `categories: ["Guide"]` (or another fitting category) and tags from the existing set (`RaspberryPi`, `Device Monitoring`, `AI`, `Tutorial`, …) or `[]`.

## Recipe body

```markdown
# <Title>

One or two sentences on what it is and why it's good.

**Prep Time:** 15 minutes  
**Cook Time:** 20 minutes  
**Total Time:** 35 minutes  
**Servings:** 4

## Ingredients

### For <Component>
- 1 lb ...

### For <Sauce>
- 2 tbsp ...

## Directions

1. Preheat the oven to 350°F.
2. ...

## Protips

- **Short Label:** One practical tip.

## Servings

**Makes 4 servings.**
```

- The time lines end in two spaces (a markdown line break). Leave out a time the recipe doesn't give rather than invent one; Cook Time is omitted for no-cook recipes.
- Use `### For <X>` subsections only when the recipe has distinct components; a single list is fine otherwise.
- Units: `cup`, `tbsp`, `tsp`, `oz`, `lb`, fractions as `1/2`, ranges with an en dash (`5–6 minutes`), temperatures as `350°F`.
- Keep the user's quantities and steps exactly. Clean up wording, split run-on steps, and move tips out of the steps into Protips, but don't change the recipe. If something is ambiguous (a missing quantity, a step that doesn't add up), ask rather than guess.
- Strip blog filler, ads and life stories from pasted recipes. Protips may include sensible tips of your own; keep them short and practical.

## Blog post body

```markdown
<!--more-->
An intro paragraph saying what the post covers and who it's for.

## <Section>
...

## Step 1: <Action>
...
```

- `<!--more-->` goes right after the front matter. Sections are `##`; no `#` title (the theme shows it).
- Write in the user's voice: first person, plain, practical, like `content/post/small-engine-care/index.md`. Use `>` blockquotes for personal asides and product links, fenced code blocks with a language for commands.
- Build the post from the user's notes. You may organise, explain and fill in well-known background, but don't invent personal experiences, results or claims the notes don't support. Check technical facts (commands, versions, flags) when you can. If the notes are too thin for a post, ask for more.

## Featured image

1. If the user attached or pointed to their own photo, use it.
2. Otherwise find a photo of the dish or topic with a licence that allows reuse without permission: Unsplash, Pexels, or Wikimedia Commons (CC0/CC BY; credit the author at the end of the post for CC BY). Use WebSearch to find candidates and the `web-fetch` agent to get the direct image URL. Don't use images from recipe blogs, stock sites with watermarks, or anything whose licence you can't confirm.
3. Download it into a new empty scratch directory, not straight into the repo, and check it:
   - `file <image>` must say JPEG or PNG (some sites serve WebP whatever the URL says). Name it `featured-image.jpg` or `featured-image.png` to match, and use that same name in `cover.image` and `resources.src`.
   - Aim for 100 KB–1 MB and roughly 1200–2000 px wide. Unsplash and Pexels take width parameters in the URL (`?w=1600`, `?auto=compress&w=1600`); use those rather than downloading the original.
   - Look at it with the Read tool to confirm it actually shows the dish or topic.
4. Copy it into the bundle.

If no suitable image turns up after a reasonable search, say so and ask the user for one rather than publishing without it.

## Publish

1. `git -C ~/repos/personal-site status --short` shows only the new bundle.
2. Commit in the repo's style, short and lowercase: `git add -- content/<section>/<slug>` then `git commit -m "add <slug>"` (plus the session's attribution line).
3. `git push origin master`. Never force-push.
4. Netlify takes a minute or two. Check the page with `curl -s -o /dev/null -w '%{http_code}' https://www.zachjandrews.com/<section>/<slug>/`, retrying a few times over about three minutes. A 404 after that usually means a future date or `draft: true`.
5. Report the live URL, the image source (and licence), and anything you changed or assumed in the user's content.

To fix a post afterwards, edit the same bundle, commit `update <slug>` and push. To take one down, `git revert` the commit and push.
