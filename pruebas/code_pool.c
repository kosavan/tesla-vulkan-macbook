/* Prueba sin Vulkan ni GPU: cc -std=c11 -O2 pruebas/code_pool.c -o code_pool && ./code_pool
 * SPDX-License-Identifier: MIT */
#ifdef NDEBUG
#undef NDEBUG
#endif
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "../tesla/tvk_code_pool.h"

static void
test_lifetime(void)
{
   struct tvk_code_pool pool = {0};
   struct tvk_code_entry *a, *b, *c, *shared, *out = NULL;
   uint8_t bytes[65] = {1};
   const uint32_t cap = 3 * 128;
   assert(tvk_code_take(&pool, cap, 1, bytes, 0, NULL, NULL, &out) == TVK_CODE_FULL);
   assert(tvk_code_take(&pool, cap, 1, bytes, UINT32_MAX, NULL, NULL, &out) == TVK_CODE_FULL);
   assert(!pool.head && !pool.used && !pool.peak);

   assert(tvk_code_take(&pool, cap, 1, bytes, 65, NULL, NULL, &a) == TVK_CODE_NEW);
   assert(a->size == 65 && a->refs == 1 && pool.used == 128);
   assert(tvk_code_take(&pool, cap, 2, bytes, 65, NULL, NULL, &b) == TVK_CODE_NEW);
   bytes[64] = 9;
   assert(a->bytes[64] == 0 && b->bytes[64] == 0);
   assert(tvk_code_take(&pool, cap, 1, bytes, 65, NULL, NULL, &c) == TVK_CODE_NEW);
   assert(a != b && a != c && b != c && pool.used == cap && pool.peak == cap);
   bytes[64] = 0;
   assert(tvk_code_take(&pool, cap, 1, bytes, 65, NULL, NULL, &shared) == TVK_CODE_SHARED);
   assert(shared == a && a->refs == 2 && pool.hits == 1 && pool.used == cap);
   uint32_t offset = a->offset;
   tvk_code_drop(&pool, a);
   assert(shared->refs == 1 && pool.used == cap);
   assert(tvk_code_take(&pool, cap, 1, bytes, 64, NULL, NULL, &out) == TVK_CODE_FULL);
   tvk_code_drop(&pool, shared);
   assert(pool.used == cap - 128);
   assert(tvk_code_take(&pool, cap, 1, bytes, 65, NULL, NULL, &out) == TVK_CODE_NEW);
   assert(out->offset == offset && out->refs == 1);
   tvk_code_drop(&pool, out);
   tvk_code_drop(&pool, b);
   tvk_code_drop(&pool, c);
   assert(!pool.head && !pool.used && pool.peak == cap);
}

/* La primera palabra simula un salto absoluto que se recalcula al cambiar de dirección. */
static void
relocate(void *ctx, uint32_t offset)
{
   uint32_t *words = ctx;
   words[0] = offset + 4;
}

static void
test_relocation(void)
{
   struct tvk_code_pool pool = {0};
   struct tvk_code_entry *a, *b, *shared;
   uint32_t x[] = {0, 7}, y[] = {0, 8}, cached[] = {0x1234, 8};
   assert(tvk_code_take(&pool, 128, 1, x, sizeof(x), relocate, x, &a) == TVK_CODE_NEW);
   assert(tvk_code_take(&pool, 128, 1, y, sizeof(y), relocate, y, &b) == TVK_CODE_NEW);
   assert(x[0] == a->offset + 4 && y[0] == b->offset + 4 && a->offset != b->offset);
   assert(!memcmp(x, a->bytes, sizeof(x)) && !memcmp(y, b->bytes, sizeof(y)));
   tvk_code_drop(&pool, a);
   /* Aunque haya un hueco, hay que buscar el código coincidente. */
   assert(tvk_code_take(&pool, 128, 1, cached, sizeof(cached), relocate, cached, &shared) == TVK_CODE_SHARED);
   assert(shared == b && b->refs == 2 && !memcmp(cached, y, sizeof(y)));
   assert(pool.used == 64 && pool.peak == 128);
   tvk_code_drop(&pool, b);
   tvk_code_drop(&pool, shared);
   assert(!pool.head && !pool.used);
}

enum { UNITS = 16, CAPACITY = 64 * UNITS, SLOTS = 48 };

struct request {
   struct tvk_code_entry *entry;
   uint32_t stage, size;
   uint8_t value;
};

static uint32_t
random_word(void)
{
   static uint32_t state = 0x5070abcd;
   state ^= state << 13;
   state ^= state >> 17;
   state ^= state << 5;
   return state;
}

/* Modelo independiente por bloques. No exige una política de elección del hueco. */
static uint32_t
check_pool(const struct tvk_code_pool *pool, const struct request *live, unsigned count)
{
   uint8_t occupied[UNITS] = {0};
   uint32_t used = 0, refs = 0;
   for (const struct tvk_code_entry *e = pool->head; e; e = e->next) {
      assert(e->offset % 64 == 0 && e->offset < CAPACITY);
      assert(e->size > 0 && e->size <= CAPACITY - e->offset);
      uint32_t n = 0;
      for (unsigned i = 0; i < count; ++i) {
         if (live[i].entry != e)
            continue;
         assert(e->stage == live[i].stage && e->size == live[i].size);
         for (uint32_t j = 0; j < e->size; ++j)
            assert(e->bytes[j] == live[i].value);
         ++n;
      }
      assert(n && e->refs == n);
      refs += n;
      for (uint32_t j = 0; j < e->size; j += 64) {
         uint32_t unit = (e->offset + j) / 64;
         assert(!occupied[unit]);
         occupied[unit] = 1;
         used += 64;
      }
   }
   assert(refs == count && used == pool->used && used <= pool->peak && pool->peak <= CAPACITY);
   uint32_t run = 0, largest = 0;
   for (unsigned i = 0; i < UNITS; ++i) {
      run = occupied[i] ? 0 : run + 64;
      if (run > largest)
         largest = run;
   }
   return largest;
}

static void
test_fragmentation(void)
{
   struct tvk_code_pool pool = {0};
   struct request live[SLOTS];
   unsigned count = 0, fragmented = 0;
   uint64_t hits = 0;
   uint32_t peak = 0;
   for (unsigned step = 0; step < 20000; ++step) {
      uint32_t largest = check_pool(&pool, live, count);
      assert(pool.hits == hits && pool.peak == peak);
      if (count == SLOTS || (count && random_word() % 3 == 0)) {
         unsigned i = random_word() % count;
         tvk_code_drop(&pool, live[i].entry);
         live[i] = live[--count];
         continue;
      }
      struct request r = { .stage = random_word() % 2, .size = 1 + random_word() % 192,
                           .value = (uint8_t)random_word() };
      if (count && random_word() % 5 == 0)
         r = live[random_word() % count];
      struct tvk_code_entry *match = NULL;
      for (unsigned i = 0; i < count; ++i) {
         if (live[i].size == r.size && live[i].value == r.value && live[i].stage == r.stage)
            match = live[i].entry;
      }
      uint8_t bytes[192];
      memset(bytes, r.value, r.size);
      r.entry = NULL;
      enum tvk_code_result result = tvk_code_take(&pool, CAPACITY, r.stage, bytes, r.size, NULL, NULL, &r.entry);
      if (match) {
         assert(result == TVK_CODE_SHARED && r.entry == match);
         ++hits;
      } else if (r.size > largest) {
         assert(result == TVK_CODE_FULL);
         if (r.size <= CAPACITY - pool.used)
            ++fragmented;
         continue;
      } else {
         assert(result == TVK_CODE_NEW && r.entry);
      }
      live[count++] = r;
      if (pool.used > peak)
         peak = pool.used;
   }
   assert(fragmented && hits && pool.hits == hits && pool.peak == peak);
   while (count) {
      check_pool(&pool, live, count);
      tvk_code_drop(&pool, live[--count].entry);
   }
   assert(!pool.head && !pool.used && pool.peak == peak);
}

int
main(void)
{
   test_lifetime();
   test_relocation();
   test_fragmentation();
   puts("code_pool: OK");
   return 0;
}
