#!/bin/sh
set -eu

usage() {
  echo "usage: scripts/demo.sh [--commits N] [DIRECTORY]" >&2
  exit 1
}

filler=0
target="/tmp/gitte-demo"
while [ $# -gt 0 ]; do
  case "$1" in
    --commits) [ $# -ge 2 ] || usage; filler="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) target="$1"; shift ;;
  esac
done

marker=".gitte-demo"
if [ -e "$target" ]; then
  if [ ! -f "$target/$marker" ]; then
    echo "demo.sh: $target exists and was not created by this script" >&2
    exit 1
  fi
  rm -rf "$target"
fi

mkdir -p "$target"
target="$(cd "$target" && pwd)"
touch "$target/$marker"

repo="$target/shop"
origin="$target/origin.git"
now="$(date +%s)"

as() {
  export GIT_AUTHOR_NAME="$1" GIT_AUTHOR_EMAIL="$2"
  export GIT_COMMITTER_NAME="$1" GIT_COMMITTER_EMAIL="$2"
}
ada() { as "Ada Example" "ada@example.com"; }
grace() { as "Grace Sample" "grace@example.com"; }
linus() { as "Linus Demo" "linus@example.com"; }
bot() { as "deps-bot" "bot@example.com"; }

stamp() {
  ts=$((now - $1 * 3600))
  export GIT_AUTHOR_DATE="$ts +0100" GIT_COMMITTER_DATE="$ts +0100"
}

commit() {
  stamp "$1"
  shift
  git add -A
  git commit -q "$@"
}

merge() {
  stamp "$1"
  git merge -q --no-ff "$2" -m "Merge branch '$2'"
}

edit() {
  file="$1"
  shift
  sed "$@" "$file" > "$file.tmp"
  mv "$file.tmp" "$file"
}

cart() {
  cat > src/cart.ts <<EOF
import { formatMoney } from "./money";

export interface LineItem {
  sku: string;
  title: string;
  quantity: number;
  unitPrice: number;
}

export class Cart {
  private items: LineItem[] = [];

  add(item: LineItem): void {
    const existing = this.items.find((entry) => entry.sku === item.sku);
    if (existing) {
      existing.quantity += item.quantity;
      return;
    }
    this.items.push(item);
  }

  remove(sku: string): void {
    this.items = this.items.filter((entry) => entry.sku !== sku);
  }

  total(): number {
    return this.items.reduce((sum, entry) => sum + entry.quantity * entry.unitPrice, 0);
  }
$1
  summary(): string {
    return \`\${this.items.length} items, \${formatMoney(this.total())}\`;
  }
}
EOF
}

money() {
  cat > src/money.ts <<EOF
export function formatMoney(cents: number, currency = "EUR"): string {
  const value = $1;
  return new Intl.NumberFormat("de-DE", { style: "currency", currency }).format(value);
}
$2
EOF
}

mkdir -p "$repo"
cd "$repo"
git init -q -b main
git config commit.gpgsign false
git config tag.gpgsign false
git config user.name "Ada Example"
git config user.email "ada@example.com"
mkdir -p src test docs assets

ada
cat > README.md <<EOF
# Demo Shop

A tiny shop used as demo data for gitte.
EOF
cat > package.json <<EOF
{
  "name": "demo-shop",
  "version": "0.1.0",
  "devDependencies": {
    "typescript": "5.8.0"
  }
}
EOF
printf 'node_modules/\ndist/\n' > .gitignore
commit $((510 + filler)) -m "chore: initial commit"

index=1
while [ "$index" -le "$filler" ]; do
  hours=$((505 + filler - index))
  if [ $((index % 10)) -eq 0 ]; then
    git checkout -q -b "history/topic-$index"
    grace
    echo "topic $index" >> docs/history.md
    commit "$hours" -m "feat: history topic $index"
    git checkout -q main
    ada
    merge "$hours" "history/topic-$index"
    git branch -q -D "history/topic-$index"
  else
    echo "entry $index" >> docs/history.md
    commit "$hours" -m "chore: history entry $index"
  fi
  index=$((index + 1))
done

ada
money "cents / 100" ""
cart ""
commit 500 -m "feat: add cart with line items"

grace
money "cents / 100" "
export function parseMoney(text: string): number {
  return Math.round(Number(text.replace(\",\", \".\")) * 100);
}"
commit 490 -m "feat: parse prices typed by customers"

ada
cat > test/cart.test.ts <<EOF
import { Cart } from "../src/cart";

test("adds up line items", () => {
  const cart = new Cart();
  cart.add({ sku: "A-1", title: "Mug", quantity: 2, unitPrice: 1250 });
  expect(cart.total()).toBe(2500);
});
EOF
commit 480 -m "test: cover cart totals"
stamp 480
git tag -a v0.1.0 -m "First usable cart"

git checkout -q -b feature/checkout
grace
cat > src/checkout.ts <<EOF
export interface Address {
  name: string;
  street: string;
  postalCode: string;
  city: string;
}

export function validate(address: Address): string[] {
  const problems: string[] = [];
  if (address.name.trim() === "") problems.push("name is missing");
  return problems;
}
EOF
commit 470 -m "feat: checkout form skeleton"

git checkout -q main
linus
money "Math.round(cents) / 100" "
export function parseMoney(text: string): number {
  return Math.round(Number(text.replace(\",\", \".\")) * 100);
}"
commit 460 -m "fix: round totals to cents"

git checkout -q feature/checkout
grace
cat >> src/checkout.ts <<EOF

export function validatePostalCode(code: string): boolean {
  return /^[0-9]{5}$/.test(code);
}
EOF
commit 450 -m "feat: validate the postal code"

git checkout -q main
ada
cat > docs/cart.md <<EOF
# Cart

A cart is a list of line items. Adding the same SKU twice raises the quantity.
EOF
commit 440 -m "docs: explain the cart model"

git checkout -q -b fix/empty-cart
linus
cart "
  isEmpty(): boolean {
    return this.items.length === 0;
  }
"
commit 430 -m "fix: show a hint when the cart is empty"
git checkout -q main
ada
merge 420 fix/empty-cart
git branch -q -D fix/empty-cart

git checkout -q feature/checkout
grace
cat > src/payment.ts <<EOF
export type PaymentMethod = "card" | "invoice" | "paypal";

export function available(total: number): PaymentMethod[] {
  return total > 50000 ? ["card", "paypal"] : ["card", "invoice", "paypal"];
}
EOF
commit 410 -m "feat: payment method selection"
git checkout -q main
ada
merge 400 feature/checkout
git branch -q -D feature/checkout

bot
cat > package.json <<EOF
{
  "name": "demo-shop",
  "version": "0.1.0",
  "devDependencies": {
    "typescript": "5.9.2"
  }
}
EOF
commit 390 -m "chore(deps): update typescript to 5.9.2"

ada
printf '\211PNG\r\n\032\n\000\000\000\rIHDR\000\000\000\001\000\000\000\001\010\006\000\000\000\037\025\304\211' > assets/logo.png
commit 380 -m "feat: add the shop logo"

linus
mkdir -p src/tax
for country in at be ch de dk es fi fr it nl pl se; do
  cat > "src/tax/$country.ts" <<EOF
export const standardRate = 0.2;
export const reducedRate = 0.1;
export const country = "$country";
EOF
done
cat > src/tax/index.ts <<EOF
export function taxFor(net: number, rate: number): number {
  return Math.round(net * rate);
}
EOF
commit 370 -m "refactor: move tax rules into one module per country" \
  -m "Every country gets its own file so that a rate change touches one place.
The lookup in src/tax/index.ts stays the only public entry point."
stamp 370
git tag -a v0.2.0 -m "Taxes per country"

git checkout -q -b feature/coupons
grace
cat > src/coupon.ts <<EOF
export interface Coupon {
  code: string;
  percent: number;
}

export function apply(total: number, coupon: Coupon): number {
  return Math.round(total * (1 - coupon.percent / 100));
}
EOF
commit 340 -m "feat: coupon codes"
cat > src/coupon.ts <<EOF
export interface Coupon {
  code: string;
  percent?: number;
  amount?: number;
}

export function apply(total: number, coupon: Coupon): number {
  if (coupon.amount !== undefined) return Math.max(0, total - coupon.amount);
  return Math.round(total * (1 - (coupon.percent ?? 0) / 100));
}
EOF
commit 320 -m "feat: percentage and fixed coupons"

git checkout -q -b fix/tax-rounding main
linus
cat > src/tax/index.ts <<EOF
export function taxFor(net: number, rate: number): number {
  return Math.round(net * rate + Number.EPSILON);
}

export function taxForBasket(nets: number[], rate: number): number {
  return taxFor(nets.reduce((sum, net) => sum + net, 0), rate);
}
EOF
commit 300 -m "fix: tax rounding for mixed baskets"

git checkout -q main
ada
cat > src/storage.ts <<EOF
import { LineItem } from "./cart";

const key = "demo-shop.cart";

export function save(items: LineItem[]): void {
  localStorage.setItem(key, JSON.stringify(items));
}

export function restore(): LineItem[] {
  return JSON.parse(localStorage.getItem(key) ?? "[]");
}
EOF
commit 280 -m "feat: persist the cart between visits, restore it on the next page load and merge it with the server cart after sign-in" \
  -m "The cart used to be lost on every reload. It now lives in localStorage under one key.

After sign-in the local cart and the server cart are merged: quantities of the same SKU add up, and the newer unit price wins."

git checkout -q -b feature/price-labels
grace
money "Math.round(cents) / 100" "
export function label(cents: number): string {
  return \"ab \" + formatMoney(cents);
}"
commit 270 -m "feat: price labels for product lists"

git checkout -q main
ada
money "Math.round(cents) / 100" "
export function parseMoney(text: string): number {
  const normalized = text.replace(/\\./g, \"\").replace(\",\", \".\");
  return Math.round(Number(normalized) * 100);
}"
commit 250 -m "fix: accept thousands separators in typed prices"

git checkout -q feature/coupons
grace
cat >> src/coupon.ts <<EOF

export function normalize(code: string): string {
  return code.trim().toLocaleUpperCase("de-DE");
}
EOF
commit 200 -m "fix: Umlaute in Gutscheincodes wie „FRÜHLING“ akzeptieren"

git checkout -q -b feature/wishlist main
ada
cat > src/wishlist.ts <<EOF
export class Wishlist {
  private skus = new Set<string>();

  add(sku: string): void {
    this.skus.add(sku);
  }

  has(sku: string): boolean {
    return this.skus.has(sku);
  }
}
EOF
commit 170 -m "feat: wishlist model"
cat >> src/wishlist.ts <<EOF

export function moveToCart(wishlist: Wishlist, sku: string): boolean {
  return wishlist.has(sku);
}
EOF
commit 140 -m "feat: move items between wishlist and cart"

git checkout -q main
linus
cat >> src/tax/index.ts <<EOF

const cache = new Map<string, number>();

export function cachedRate(country: string, load: () => number): number {
  if (!cache.has(country)) cache.set(country, load());
  return cache.get(country)!;
}
EOF
commit 120 -m "perf: cache tax lookups"

grace
edit src/checkout.ts \
  -e 's/"name is missing"/"Please enter your name."/' \
  -e 's/if (address.name.trim() === "") /if (address.name.trim().length < 2) /'
edit src/payment.ts -e 's/total > 50000/total > 100000/'
commit 110 -m "fix: clearer validation messages and a higher invoice limit"

git checkout -q -b spike/offline-cache
linus
echo "export const offline = true;" > src/offline.ts
edit src/storage.ts -e 's/const key = "demo-shop.cart";/const key = "demo-shop.cart.v2";/'
commit 100 -m "wip: offline cache experiment"

git checkout -q -b fix/postal-code-at main
grace
edit src/checkout.ts -e 's/{5}/{4,5}/'
commit 95 -m "fix: accept four-digit postal codes for Austria"
git checkout -q main
ada
merge 85 fix/postal-code-at
git branch -q -D fix/postal-code-at

git checkout -q -b release/0.2 v0.2.0
linus
edit src/tax/index.ts -e 's/Math.round(net \* rate)/Math.round(net * rate + Number.EPSILON)/'
commit 290 -m "fix: backport the tax rounding fix"
edit package.json -e 's/"version": "0.1.0"/"version": "0.2.1"/'
commit 285 -m "chore: release 0.2.1"
stamp 285
git tag -a v0.2.1 -m "Tax rounding"

git checkout -q main
ada
git mv docs/cart.md docs/model.md
cat > docs/release.md <<EOF
# Release

1. Update the version in package.json.
2. Tag the commit.
3. Push the tag.
EOF
commit 72 -m "docs: describe the release steps"

linus
edit src/tax/de.ts -e 's/standardRate = 0.2/standardRate = 0.19/' -e 's/reducedRate = 0.1/reducedRate = 0.07/'
edit src/tax/fr.ts -e 's/reducedRate = 0.1/reducedRate = 0.055/'
edit src/tax/nl.ts -e 's/standardRate = 0.2/standardRate = 0.21/' -e 's/reducedRate = 0.1/reducedRate = 0.09/'
commit 60 -m "fix: correct the tax rates for de, fr and nl"

ada
cat > README.md <<EOF
# Demo Shop

A tiny shop with a cart, a checkout and taxes per country. It exists as demo data for gitte.

## Features

- Cart with line items and a delivery estimate
- Checkout with address validation
- Taxes for twelve countries
EOF
edit docs/model.md -e 's/raises the quantity./raises the quantity instead of adding a second line./'
commit 50 -m "docs: rewrite the readme and sharpen the cart model"

bot
edit package.json -e 's/"typescript": "5.9.2"/"typescript": "5.9.3"/'
commit 45 -m "chore(deps): update typescript to 5.9.3"

git checkout -q -b feature/search
grace
cat > src/search.ts <<EOF
import { LineItem } from "./cart";

export function search(items: LineItem[], query: string): LineItem[] {
  return items.filter((item) => item.title.includes(query));
}
EOF
commit 40 -m "feat: search products by title"
cat > src/search.ts <<EOF
import { LineItem } from "./cart";

export function search(items: LineItem[], query: string): LineItem[] {
  const matches = items.filter((item) => item.title.includes(query));
  return matches.sort((a, b) => Number(b.title === query) - Number(a.title === query));
}
EOF
commit 26 -m "feat: rank exact matches first"
git checkout -q main

git init -q --bare -b main "$origin"
git remote add origin "$origin"
git push -q -u origin main fix/tax-rounding release/0.2 feature/search
git push -q origin v0.1.0 v0.2.0 v0.2.1
git push -q -u origin feature/coupons~1:refs/heads/feature/coupons

git checkout -q -b review/expired-coupons feature/coupons~1
linus
cat >> src/coupon.ts <<EOF

export function expired(validUntil: Date, today: Date): boolean {
  return validUntil.getTime() < today.getTime();
}
EOF
commit 190 -m "fix: reject expired coupons"
git push -q origin review/expired-coupons:feature/coupons

git checkout -q -b renovate/eslint-9 main
bot
cat > package.json <<EOF
{
  "name": "demo-shop",
  "version": "0.1.0",
  "devDependencies": {
    "eslint": "9.4.0",
    "typescript": "5.9.3"
  }
}
EOF
commit 30 -m "chore(deps): add eslint 9.4.0"
git push -q origin renovate/eslint-9

git checkout -q main
git branch -q -D review/expired-coupons renovate/eslint-9
git branch -q -u origin/feature/coupons feature/coupons
git fetch -q origin

ada
cart "
  isEmpty(): boolean {
    return this.items.length === 0;
  }

  deliveryEstimate(today: Date): Date {
    const estimate = new Date(today);
    estimate.setDate(estimate.getDate() + 2);
    return estimate;
  }
"
commit 20 -m "feat: show a delivery estimate in the cart"
cart "
  isEmpty(): boolean {
    return this.items.length === 0;
  }

  deliveryEstimate(today: Date): Date {
    const estimate = new Date(today);
    estimate.setDate(estimate.getDate() + 2);
    while (estimate.getDay() === 0 || estimate.getDay() === 6) {
      estimate.setDate(estimate.getDate() + 1);
    }
    return estimate;
  }
"
commit 3 -m "fix: delivery estimate on weekends"

git checkout -q feature/search
grace
edit src/search.ts \
  -e 's/item.title.includes(query)/fold(item.title).includes(fold(query))/' \
  -e 's/b.title === query/fold(b.title) === fold(query)/' \
  -e 's/a.title === query/fold(a.title) === fold(query)/'
cat >> src/search.ts <<EOF

function fold(text: string): string {
  return text.normalize("NFKD").toLowerCase();
}
EOF
commit 10 -m "fix: ignore case and accents when searching"

git checkout -q -b chore/ci main
ada
mkdir -p .github/workflows
cat > .github/workflows/ci.yml <<EOF
name: ci
on: [push]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: npm test
EOF
edit README.md -e 's/^- Taxes for twelve countries$/- Taxes for twelve countries, tested on every push/'
commit 1 -m "chore: run the tests on every push"

git checkout -q main
ada
echo "export const giftWrap = 250;" > src/gift.ts
git add -A
stamp 2
git stash push -q -m "wip: gift wrapping"

git worktree add -q "$target/shop-tax-fix" fix/tax-rounding
echo "// TODO: check Swiss rounding to 5 Rappen" >> "$target/shop-tax-fix/src/tax/ch.ts"
git worktree add -q --detach "$target/shop-v0.1" v0.1.0
git worktree add -q "$target/shop-release" release/0.2
git worktree add -q "$target/shop-search" feature/search
edit "$target/shop-search/src/search.ts" \
  -e 's/query: string)/query: string, limit = 20)/' \
  -e 's/return matches.sort(/return matches.slice(0, limit).sort(/'
git worktree add -q "$target/shop-wishlist" feature/wishlist
edit "$target/shop-wishlist/src/wishlist.ts" \
  -e 's/return wishlist.has(sku);/return wishlist.has(sku) \&\& wishlist.remove(sku);/' \
  -e 's/this.skus.add(sku);/this.skus.add(sku.trim());/'
cat >> "$target/shop-wishlist/src/wishlist.ts" <<EOF

export const maxWishlistItems = 50;
EOF
edit "$target/shop-wishlist/README.md" -e 's/A tiny shop used/A tiny shop with a wishlist, used/'
echo "wishlist sharing: later" > "$target/shop-wishlist/notes.txt"

cat >> src/storage.ts <<EOF

export function clear(): void {
  localStorage.removeItem(key);
}
EOF
edit package.json -e 's/"version": "0.1.0"/"version": "0.3.0"/'
git add src/storage.ts package.json
edit src/checkout.ts \
  -e 's/"Please enter your name."/"Please enter your full name."/' \
  -e 's/{4,5}/{4,6}/'
edit src/payment.ts -e 's/"card" | "invoice" | "paypal";/"card" | "invoice" | "paypal" | "giftcard";/'
edit src/tax/ch.ts -e 's/standardRate = 0.2/standardRate = 0.081/' -e 's/reducedRate = 0.1/reducedRate = 0.026/'
cat >> README.md <<EOF

## Development

Run the tests with \`npm test\`.
EOF
rm docs/release.md
mkdir -p notes
echo "- ask Grace about coupon stacking" > notes/todo.md

unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL GIT_AUTHOR_DATE GIT_COMMITTER_DATE

cat <<EOF
Demo data: $target

  shop            main repository, 2 commits ahead of origin, with staged,
                  edited, deleted and new files and one stash
  shop-tax-fix    worktree on fix/tax-rounding with an open change
  shop-search     worktree on feature/search, 1 ahead, with an open change
  shop-wishlist   worktree on feature/wishlist with edited and new files
  shop-release    worktree on release/0.2, clean
  shop-v0.1       detached worktree at tag v0.1.0
  origin.git      local remote, so push, pull and fetch need no network

Branches worth a look:
  feature/coupons       1 ahead and 1 behind origin
  feature/price-labels  conflicts with main in src/money.ts
  feature/search        1 ahead of origin
  feature/wishlist      local only, not merged
  chore/ci              local only
  spike/offline-cache   local only
  release/0.2           maintenance branch with tag v0.2.1
  origin/renovate/eslint-9  exists only on the remote

Run: zig-out/bin/gitte $repo
Run this script again to reset everything.
EOF
