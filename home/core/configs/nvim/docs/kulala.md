# Kulala HTTP and GraphQL workflow

คู่มือนี้อธิบาย workflow ที่ config ชุดนี้ตั้งไว้ให้
[kulala.nvim](https://github.com/mistweaverco/kulala.nvim) โดยอ้างอิง revision
ที่บันทึกใน `nvim-pack-lock.json` เป็นหลัก หากตัวอย่างจากอินเทอร์เน็ตขัดกับ
`:help kulala` ให้ยึด help และ source ของ revision ที่ติดตั้งอยู่

## Quick start

ต้องมี:

- Neovim 0.12 ขึ้นไป
- `git`, `curl` และ `tree-sitter` CLI
- network access ในครั้งแรก เพื่อให้ `vim.pack` ติดตั้ง plugin และให้ Kulala
  ดาวน์โหลด `kulala-core` กับ HTTP parser

สร้าง project ขั้นต่ำ:

```text
my-api/
├── .gitignore
├── http-client.env.json
├── http-client.private.env.example.json
├── http-client.private.env.json
└── http/
    └── health.http
```

เพิ่ม private file ลง `.gitignore`:

```gitignore
http-client.private.env.json
```

ชื่อ pattern ที่ไม่มี `/` ครอบคลุมไฟล์ชื่อนี้ใน subdirectory ด้วย

สร้าง `http-client.env.json`:

```json
{
  "$schema": "https://raw.githubusercontent.com/mistweaverco/kulala.nvim/main/schemas/http-client.env.schema.json",
  "$kulalaShared": {
    "$kulalaDefaultHeaders": {
      "Accept": "application/json"
    }
  },
  "local": {
    "API_URL": "http://localhost:3000"
  },
  "dev": {
    "API_URL": "https://api.dev.example.com"
  }
}
```

สร้าง template ที่ commit ได้ชื่อ `http-client.private.env.example.json`:

```json
{
  "local": {
    "API_TOKEN": ""
  },
  "dev": {
    "API_TOKEN": ""
  }
}
```

จากนั้น copy และใส่ค่าจริง:

```sh
cp http-client.private.env.example.json http-client.private.env.json
```

ตัวอย่าง `http/health.http`:

```http
### Health
GET {{API_URL}}/health HTTP/1.1
Authorization: Bearer {{API_TOKEN}}
```

เปิดไฟล์ เลือก environment ด้วย `<leader>ke` แล้วส่ง request ด้วย
`<leader>kr` ค่าเริ่มต้นของ config คือ `local` และการเลือก environment
ถูกเก็บตาม project/environment root: ไฟล์หลายไฟล์ใต้ root เดียวกันใช้ค่าที่
เลือกเดียวกัน แต่ project หรือ service subdirectory ที่มี env file ของตัวเอง
จะไม่เปลี่ยน environment ข้ามกัน คำสั่ง run, replay, inspect, copy และ download
schema จะ activate environment ของ source buffer ก่อนเรียก Kulala เสมอ แม้
ระหว่างรอ catalog ผู้ใช้จะสลับไปอีก buffer แล้วก็ตาม
เมื่ออยู่ใน `.http`/`.rest` lualine จะแสดง `ENV <name>` ของ environment ที่
active อยู่; ชื่อที่มีคำว่า `prod` จะแสดงด้วยสี error เพื่อเตือนก่อนส่ง request
Kulala ใช้ log level `2` เพื่อแสดง warning/error แต่ซ่อน routine info อย่าง
`Loading environments…` ซึ่งมิฉะนั้นจะค้างเป็นข้อความล่าสุดใต้ statusline
ค่าที่ persist ไว้จะถูกตรวจเทียบกับ environment catalog ของ project ทุกครั้งที่
เข้า HTTP buffer หากชื่อเดิมถูกลบ จะเลือก default เมื่อยังมีจริง มิฉะนั้นเลือก
non-production environment แรกตามชื่อ และเลือก production อัตโนมัติเฉพาะเมื่อ
ไม่มี environment อื่น หาก project ไม่มี environment จะซ่อน component แทนการ
แสดงชื่อ stale

เมื่อ request สำเร็จ config จะย้าย response จาก transient upstream UI ไปเป็น
unlisted `kulala_result` buffer ที่มีชื่อจาก source file, ลำดับ history และชื่อ
request เช่น `kulala-result://orders-12/003-Create-Order` แต่ละ `.http` buffer
มี history ของตัวเองและใช้ result window ร่วมกันแบบเดียวกับ database workflow
ทั้งสอง workflow เก็บ result ปกติใน `nofile` buffer โดยไม่เขียน response ลง
disk หรือ session Result เหล่านี้ไม่แสดงปนใน bufferline หรือ
`<leader>fb`; เปิดและสลับผ่าน result workflow ด้านล่างเท่านั้น

เมื่อสลับระหว่าง `.http`/`.rest` buffers result window จะตาม source ปัจจุบัน:
แต่ละ source จำ result ที่เลือกไว้ล่าสุดของตัวเอง และ source ที่ยังไม่มี history
จะไม่มี result pane แสดงอยู่ เมื่อกลับไป source ที่มี history config จะเปิด
active result ของ source นั้นอีกครั้ง โดยรักษาให้มี result pane เพียงหนึ่ง
หน้าต่างและไม่สะสม split ระหว่าง `A → B(no result) → A`

result window เปิด `winfixbuf` และ re-assert lock เมื่อเข้า window แบบเดียวกับ
database workflow ดังนั้น `:buffer`, `:bnext` หรือคำสั่งเปิดไฟล์จะไม่แทนที่
result pane โดยไม่ตั้งใจ และ pane ownership guard จะ restore result หาก plugin พยายาม
แทนผ่าน window API การนำทาง buffer ปกติจะไปทำงานใน editor window; หากไม่มี
editor window เหลือ config จะสร้าง split จาก source buffer เดิมก่อนแล้ว route
bufferline และ Snacks picker ไปที่ split นั้น จึงเปลี่ยน buffer ปกติได้โดยไม่
แตะหรือสร้าง result pane ซ้ำและไม่เกิดการ restore แบบกระพริบ ส่วน `[b`/`]b`
ภายใน result pane สงวนไว้สำหรับ result history; `<CR>`, การลบ result และการ
sync source เป็นการเปลี่ยน pane ที่ config อนุญาตโดยตั้งใจ

เมื่อเริ่มส่ง request Fidget จะแสดง spinner พร้อม method, environment และชื่อ
request (ถ้ามี) เมื่อเสร็จแล้วจะแสดง HTTP status กับเวลาที่ใช้
แต่ละ request มี progress handle แยกกัน การยิง request ถัดไปจึงไม่หยุด handle
ก่อนหน้า และ completion ที่กลับไม่ตามลำดับจะปิดเฉพาะ handle ที่ match กัน
หาก Fidget หมดเวลาจะแสดง `Timed out` เฉพาะ progress UI; source ownership ยัง
อยู่ต่อเพื่อรับ late response และจะหมดอายุด้วย safety window แยกต่างหาก

source buffer/path จะถูกบันทึกตั้งแต่ก่อนเริ่ม request เพื่อไม่พึ่ง
`kulala.db.current_buffer` ซึ่งเป็น global และอาจเปลี่ยนเมื่อยิง request จากอีก
buffer ระหว่างที่ request แรกยังทำงาน Response จะถูกเก็บใน history ของ source
เดิมเสมอ และ auto-open เฉพาะเมื่อ source นั้นยังเป็น HTTP buffer ที่ active;
response ของ A ที่กลับขณะ B active จะปิด transient upstream response UI แล้ว
re-assert เฉพาะ managed result ของ B จึงไม่เข้า result pane ของ B แม้ชั่วคราว

## Keymaps

`<leader>k` เป็น namespace ของ Kulala ส่วน database workflow ใช้ `<leader>r`

| Keymap | Scope | การทำงาน |
|---|---|---|
| `<leader>kb` | global | เปิด HTTP scratchpad |
| `<leader>kr` | HTTP buffer | ส่ง request ใต้ cursor หรือ visual selection |
| `<leader>ka` | HTTP buffer | ส่งทุก request ใน buffer |
| `<leader>kC` | HTTP buffer | ยกเลิก request ที่กำลังทำงาน (และรายการที่รออยู่ล่าสุดก่อน) |
| `<leader>kl` | HTTP buffer | ส่ง request ล่าสุดซ้ำ |
| `<leader>kf` | HTTP buffer | ค้นหา named request |
| `<leader>ke` | HTTP buffer | เลือก environment |
| `<leader>kg` | HTTP buffer | ดาวน์โหลด GraphQL schema |
| `<leader>ks` | HTTP buffer | ค้น Query/Mutation พร้อม preview type, arguments, child fields และ docs |
| `<leader>kh` | HTTP/result buffer | เลือก response จาก history ของ source ปัจจุบัน |
| `<leader>kx` | HTTP/result buffer | ล้าง result history ทั้งหมดของ source ปัจจุบัน |
| `<leader>kd` | HTTP/result buffer | ส่ง request ปัจจุบันและบันทึก response เป็น named example |
| `<leader>kv` | HTTP/result buffer | ค้นหาและเปิด saved examples ของ project |
| `<leader>ki` | HTTP buffer | ดู request หลัง resolve variables แบบ preview |
| `K` | GraphQL field ใน HTTP buffer | ดู type และ schema documentation โดยไม่แสดง resolved headers |
| `<leader>ko` | HTTP buffer | เปิด result ล่าสุดของ source ปัจจุบัน |
| `<leader>kc` | HTTP buffer | copy request เป็น cURL |
| `<leader>kn` | HTTP buffer | ไป request ถัดไป |
| `<leader>kp` | HTTP buffer | ไป request ก่อนหน้า |

ภายใน `kulala_result` buffer ใช้:

- `[b` และ `]b` เพื่อวน response ก่อนหน้า/ถัดไปเฉพาะ source เดียวกัน พร้อม
  popup มุมขวาล่างที่ชี้ result ปัจจุบันและปิดเอง
- `<leader>kh` เพื่อเลือก response history
- `<leader>bd` หรือ `:bd` เพื่อลบ result buffer ปัจจุบัน
- `<leader>br` เพื่อตั้งชื่อ result; ชื่อ buffer จะเปลี่ยนตาม
- `<leader>kx` เพื่อบันทึก result ปัจจุบันเป็น named example โดยไม่ต้องยิงซ้ำ
- `B`, `H`, `A`, `O`, `S` เพื่อดู body, headers, ทั้งคู่, script output และ stats
- `<CR>` เพื่อกลับไป request
- `q` เพื่อปิด result window โดยเก็บ buffer/history ไว้

managed result ไม่ทำ shortcut `V` สำหรับ resolved-request verbose โดยตั้งใจ
เพราะ view นั้นอาจมี authentication headers; หากต้องตรวจจริงให้กลับ source
buffer แล้วใช้ `<leader>ki` อย่างชัดเจน

resolved-request inspect เป็น non-focusable preview จึงไม่ดึง cursor ออกจาก
source buffer และไม่ต้องเข้า float ไปกดปิด Preview จะปิดเมื่อขยับ cursor,
เริ่ม insert, ออกจาก buffer/window หรือครบ 15 วินาที เพื่อลดเวลาที่ resolved
headers และ secret ค้างบนหน้าจอ

History นี้แยกตาม source buffer และอยู่ตลอดอายุ Neovim process เท่านั้น
upstream global response store ยังเก็บไว้ภายในเพื่อไม่ให้ response variables,
request chaining และ replay พัง แต่จะไม่ถูกใช้เป็นลำดับ history ของ result UI

## Named response examples

ตั้งชื่อ request block ด้วย `###` ก่อน:

```http
### DailyActiveMachines
GRAPHQL {{URL}}

query DailyActiveMachines {
  dailyActiveMachines {
    machineCount
  }
}
```

วาง cursor ใน block แล้วกด `<leader>kx`, ใส่ชื่อ example เช่น
`normal-dev` หรือ `empty-series` จากนั้น config จะส่ง request ผ่าน environment
และ Fidget workflow เดิม เมื่อ response กลับมาจะบันทึกเฉพาะ response ที่มี
request context ID ตรงกับการสั่งครั้งนั้น จึงไม่สลับ example เมื่อยิงหลาย
buffer พร้อมกันหรือ response กลับไม่ตามลำดับ

HTTP status ที่มี response จริง เช่น `200`, `400` หรือ `404` บันทึกเป็น
example ได้ทั้งหมด; transport failure ที่ไม่มี response จะไม่สร้างไฟล์
หากชื่อเดิมมีอยู่แล้วต้องเลือก `Overwrite` ก่อนจึงจะส่ง replacement request
request block ที่ไม่มีชื่อจะถูกปฏิเสธก่อนส่ง

Examples ของ workflow นี้เก็บใน project repository:

```text
.kulala/examples/
└── Penstock/
    └── v2/
        └── Dashboard/
            └── dailyActiveMachines.http/
                └── DailyActiveMachines/
                    ├── normal-dev/
                    │   ├── metadata.json
                    │   └── response.json
                    └── unauthorized/
                        ├── metadata.json
                        └── response.json
```

directory ใช้ project-relative source file ตามด้วย request name และ example name
จึงอ่านได้ตรงกับ collection ใน Git และ review diff ได้ง่าย ชื่อ path component
จะถูก normalize เพื่อป้องกัน path traversal ไฟล์เขียนแบบ atomic และตั้ง
permission เป็น `0600` เท่าที่ filesystem รองรับ Metadata เก็บชื่อ project/source/request,
environment, method, status, content type และเวลา แต่ไม่เก็บ resolved URL,
request body, request headers หรือ response headers

response body อาจมี token, PII หรือข้อมูลจริงได้แม้ headers จะไม่ถูกบันทึก
จึงต้องตรวจข้อมูลก่อน commit หรือแชร์ไฟล์ใน repository

กด `<leader>kv` จาก HTTP หรือ result buffer เพื่อเปิด Snacks picker:

- รายการของ request block ใต้ cursor จะถูกเรียงก่อนรายการอื่นใน project
- request block ที่มี saved examples จะแสดง `Examples: <count>` ต่อท้ายบรรทัด `###`
- examples ของ request buffer ที่กำลัง focus จะแสดง marker `●` ใน picker
- แต่ละรายการแสดง source file และสามารถพิมพ์ชื่อไฟล์หรือ path เพื่อกรองได้
- กด `<C-r>` เพื่อ rename และ `<C-x>` เพื่อลบหลังยืนยัน (`<C-d>`/`<C-u>` ยังคงใช้เลื่อนรายการตามปกติ)
- preview แสดง metadata ที่ปลอดภัยและ response body
- `<CR>` เปิด body เต็มใน read-only, unlisted `kulala_example` buffer
- `q` หรือ `<CR>` ใน full viewer จะกลับไป request block ต้นทาง

หาก completion กระพริบหรือไม่แสดงรายการ ให้กด `<leader>k?` หรือใช้
`:KulalaGraphQLHealth` เพื่อตรวจ HTTP buffer, `kulala-core-lsp`, endpoint ของ
active environment และตำแหน่ง cursor พร้อมคำแนะนำแก้ไข

viewer ไม่แสดงใน bufferline, ไม่บันทึกลง session และไม่แทนที่ result pane
Examples คงอยู่หลัง restart ต่างจาก in-memory response history หากต้องการ
เก็บ private ให้เพิ่ม `.kulala/examples/` ใน `.gitignore` หรือแยก project-local
storage ตาม policy ของทีม

## REST requests

แบ่ง request ด้วย `###` และตั้งชื่อทุก request ที่ต้องค้นหา, import, อ้าง
response หรือเก็บ example:

```http
### GetUser
GET {{API_URL}}/users/{{USER_ID}} HTTP/1.1
Authorization: Bearer {{API_TOKEN}}

###

### UpdateUser
PATCH {{API_URL}}/users/{{USER_ID}} HTTP/1.1
Authorization: Bearer {{API_TOKEN}}
Content-Type: application/json

{
  "displayName": "New name"
}
```

ตัวแปรที่ขึ้นต้นด้วย `@` อยู่ใน document:

```http
@USER_ID = 42
```

ค่าคงที่ของ project และ environment ควรอยู่ใน `http-client.env.json`
ส่วน secret ควรอยู่ใน `http-client.private.env.json`

## GraphQL requests และ completion

ใช้ `.http` เมื่อต้องส่ง request และใช้ `.graphql`/`.gql` สำหรับ schema,
fragments หรือ operation source ที่ GraphQL LSP ของ project ดูแล

```http
### GetUser
GRAPHQL {{GRAPHQL_URL}} HTTP/1.1
Authorization: Bearer {{API_TOKEN}}
Content-Type: application/json

query GetUser($id: ID!) {
  user(id: $id) {
    id
    displayName
  }
}

{
  "id": "42"
}
```

Kulala ให้ HTTP และ embedded GraphQL schema completion ผ่าน built-in LSP
แต่ revision ปัจจุบันอาจจำ nested selection ล่าสุดหลังเจอ `}` ทำให้ตำแหน่ง
parent ยังเสนอ child fields ของ block ที่ปิดไปแล้ว config จึงใช้ Tree-sitter หา
selection path ที่ active และส่ง synthetic completion probe ผ่าน
`plugins.kulala.completion`; LSP source ปกติและ buffer words จะถูกปิดเฉพาะตอน
cursor อยู่ใน embedded GraphQL เพื่อไม่ให้ผลที่ context ผิดปนกลับมา

ก่อนใช้ GraphQL completion:

1. เลือก environment ด้วย `<leader>ke` และตรวจว่า environment มี `URL` ของ GraphQL server
2. กด `<leader>kg` ได้จากทุกบรรทัดใน HTTP buffer; ไม่จำเป็นต้องอยู่ใน request block
3. รอ notification ว่า schema ถูกดาวน์โหลดเข้า cache ของ `kulala-core`
4. กด `<leader>ks` จาก HTTP buffer เพื่อค้น root fields ของทั้ง Query และ Mutation
5. ดู named return type, arguments, description และ child fields ใน preview
   (ข้อมูลของแต่ละรายการจะโหลดเมื่อเลือกและ cache ไว้ตลอดอายุ picker)
   จากนั้นกด Enter เพื่อแทรกชื่อ root field
6. หรือกลับเข้า insert mode แล้วเรียก completion ภายใน selection set

ใน JSON variables block กด `C-space` ได้เช่นเดียวกัน ระบบจะสร้าง probe จาก
ชนิดของตัวแปร เช่น `DailyMachineRefillFilter` แล้วเสนอ input fields จาก schema
cache; เมื่อ cursor อยู่ที่ค่าของ field ที่เป็น enum จะเสนอค่าที่ถูกต้อง เช่น
`FULL`, `PARTIAL` และ `SETUP` โดยตรง ส่วน `K` ใน selection set จะใช้ตัวแสดง
field documentation ของ workflow นี้ และ `K` บน JSON variables จะยังขึ้นกับ
ความสามารถของ `kulala-core-lsp` ในรุ่นที่ติดตั้ง

Schema cache ของ revision นี้อยู่ใน persistent store ของ `kulala-core` และ
ใช้ `host[:port]` เป็น key ไม่ได้สร้าง `*.graphql-schema.json` ข้าง `.http`
ดังนั้น endpoint หลายตัวที่ใช้ host และ port เดียวกันแต่คนละ path จะใช้ cache
ร่วมกัน

หาก endpoint ปิด introspection ให้จัดเตรียม schema ผ่าน workflow ของ project
GraphQL LSP แทนการพยายามดาวน์โหลดจาก production

GraphQL LSP เดิมไม่ถูก attach กับ `.http` เพราะไม่เข้าใจ URL, headers,
environment และ HTTP request delimiters:

```text
*.graphql / *.gql  -> project GraphQL LSP
*.http / *.rest    -> Kulala LSP, รวม embedded GraphQL
```

กด `K` บน GraphQL field เพื่อดู type และ schema documentation Config จะค้น
field จาก completion ของ parent selection และไม่เรียก `textDocument/hover`
เพราะ hover ของ Kulala 0.29.1 fallback เป็น resolved-request inspection ซึ่งมี
headers จาก private environment ได้ ส่วน Schema Explorer ใช้ completion probes
เช่นกันและไม่เรียก hover ข้อจำกัดของ Schema Explorer revision นี้คือ type ใน
preview อาจเป็น named type โดยไม่มี list/non-null wrapper (`[]`/`!`)

## Environment และ private secrets

public และ private file ใช้ environment name กับ variable name ชุดเดียวกันได้:

`http-client.env.json`:

```json
{
  "local": {
    "GRAPHQL_URL": "http://localhost:4100/graphql"
  },
  "dev": {
    "GRAPHQL_URL": "https://identity.dev.example.com/graphql"
  }
}
```

`http-client.private.env.json`:

```json
{
  "local": {
    "API_TOKEN": "local-token"
  },
  "dev": {
    "API_TOKEN": "dev-token"
  }
}
```

request ใช้ชื่อเดียวโดยไม่ต้องมีเงื่อนไข:

```http
Authorization: Bearer {{API_TOKEN}}
```

เมื่อเลือก `local` จะได้ local token และเมื่อเลือก `dev` จะได้ dev token

Kulala ค้นทั้ง `http-client.env.json` และ
`http-client.private.env.json` ย้อนขึ้นไปตาม parent directories ภายใน
repository แล้ว merge จากระดับบนลงมาระดับใกล้ `.http`:

```text
repository public/private
        ↓ override
service public/private
        ↓ override
request subdirectory public/private
```

private file ถูก merge หลัง public file จึงสามารถ override key เดียวกันได้
แต่ควรประกาศ secret เฉพาะใน private file เพื่อลดโอกาส commit ค่าจริง

config นี้เก็บเฉพาะ “ชื่อ environment ที่เลือก” ใน
`vim.g.KulalaProjectEnvironments` โดย key คือ directory ของ env file ที่ใกล้
request ที่สุด (fallback เป็น Git root/directory เมื่อไม่มี env file) ไม่เก็บ
ค่า token หรือ secret ลงตัวแปรนี้ การเลือกจึงแชร์ระหว่าง `.http` buffers ของ
project เดียวกันและแยกออกจาก project/subproject อื่น

## หลาย independent projects

ให้แต่ละ repository เป็น security boundary ของตัวเอง:

```text
Projects/
├── ecommerce/
│   ├── http-client.env.json
│   ├── http-client.private.env.json
│   └── http/
├── internal-tools/
│   ├── http-client.env.json
│   ├── http-client.private.env.json
│   └── http/
└── payment-platform/
    ├── http-client.env.json
    ├── http-client.private.env.json
    └── http/
```

ไม่ควรวาง private env ไว้ที่ `Projects/` เพื่อแชร์ทุก repository เพราะชื่อ
environment และ token อาจถูกนำไปใช้ผิด project สำหรับค่าที่ต้องแชร์ทุก
project จริง ๆ ให้ใช้ system environment อย่างระมัดระวัง

## หนึ่ง project ที่มีหลาย backend services

วางค่าร่วมที่ root และ override endpoint/secret ในแต่ละ service:

```text
ecommerce/
├── .gitignore
├── http-client.env.json
├── http-client.private.env.example.json
└── services/
    ├── gateway/
    │   ├── schema.graphql
    │   └── http/
    │       ├── http-client.env.json
    │       ├── http-client.private.env.example.json
    │       ├── http-client.private.env.json
    │       └── gateway.http
    ├── identity/
    │   ├── schema.graphql
    │   └── http/
    │       ├── http-client.env.json
    │       ├── http-client.private.env.example.json
    │       ├── http-client.private.env.json
    │       ├── auth.http
    │       └── users.http
    └── billing/
        ├── schema.graphql
        └── http/
            ├── http-client.env.json
            ├── http-client.private.env.example.json
            ├── http-client.private.env.json
            └── invoices.http
```

root public env:

```json
{
  "$kulalaShared": {
    "ORGANIZATION": "example",
    "$kulalaDefaultHeaders": {
      "Accept": "application/json"
    }
  },
  "local": {
    "ENV_NAME": "local"
  },
  "dev": {
    "ENV_NAME": "dev"
  }
}
```

`services/identity/http/http-client.env.json`:

```json
{
  "local": {
    "GRAPHQL_URL": "http://localhost:4100/graphql"
  },
  "dev": {
    "GRAPHQL_URL": "https://identity.dev.example.com/graphql"
  }
}
```

`services/identity/http/http-client.private.env.json`:

```json
{
  "local": {
    "API_TOKEN": "identity-local-token"
  },
  "dev": {
    "API_TOKEN": "identity-dev-token"
  }
}
```

ไฟล์ใน identity จะได้รับ `ORGANIZATION` กับ `ENV_NAME` จาก root และ
`GRAPHQL_URL`/`API_TOKEN` จาก identity โดยอัตโนมัติ

เพราะแต่ละ service มี env file ใกล้ request ที่สุดต่างกัน `<leader>ke` จึงจำ
environment แยกต่อ gateway, identity และ billing ได้ ตัวอย่างเช่น identity
เลือก `dev` อยู่พร้อมกับ billing เลือก `local` ได้โดยไม่แย่ง global selection
กัน; ก่อนยิง request config จะส่งค่าของ source service เข้า Kulala ชั่วขณะ

## การส่งค่าระหว่าง requests และ files

เลือกกลไกให้ตรงอายุของข้อมูล:

| ข้อมูล | กลไก |
|---|---|
| endpoint และค่าคงที่ | public environment file |
| API key/client secret | private environment file |
| ค่าร่วมใน document | `@VARIABLE` หรือ `### Shared` |
| response ของ named request | request reference |
| flow จากอีก `.http` | `import` และ `run` |
| ค่าชั่วคราวใน request เดียว | `request.variables` |
| runtime value ข้ามไฟล์/restart | `client.global` |

อ้าง response ของ named request:

```http
### Login
POST {{API_URL}}/login HTTP/1.1
Content-Type: application/json

{
  "username": "{{USERNAME}}",
  "password": "{{PASSWORD}}"
}

###

### Profile
GET {{API_URL}}/me HTTP/1.1
Authorization: Bearer {{Login.response.body.$.token}}
```

ต้องรัน `Login` ก่อน มิฉะนั้น reference ที่ resolve ไม่ได้อาจถูกส่งเป็น
ข้อความเดิม ใช้ `run #Login` เมื่อต้องการสร้าง flow ที่สั่งครั้งเดียว

นำ request จากไฟล์อื่นและสั่ง dependency ก่อน request หลัก:

```http
import ./shared/auth.http

### ProfileFlow
run #Login

GET {{API_URL}}/me HTTP/1.1
```

ถ้าต้องส่งค่าที่สร้างตอน runtime ข้ามไฟล์ ให้ auth request เก็บค่า:

```http
### Login
POST {{API_URL}}/login HTTP/1.1
Content-Type: application/json

{
  "username": "{{USERNAME}}",
  "password": "{{PASSWORD}}"
}

> {%
  const key = "ecommerce." + request.environment.get("ENV_NAME") + ".auth-token";
  client.global.set(key, response.body.json.token);
%}
```

และ request ในอีกไฟล์ดึงมาเป็น request-scoped variable:

```http
### Profile
< {%
  const key = "ecommerce." + request.environment.get("ENV_NAME") + ".auth-token";
  request.variables.set("AUTH_TOKEN", client.global.get(key));
%}

GET {{API_URL}}/me HTTP/1.1
Authorization: Bearer {{AUTH_TOKEN}}
```

`client.global.set/get` persist ข้าม request และ Neovim restarts ผ่าน
`kulala-core` จึงต้อง namespace ด้วย project และ environment เช่นตัวอย่าง
ห้ามใช้ชื่อกว้างอย่าง `TOKEN` สำหรับหลาย project และควรล้างเมื่อหมดอายุ

## Kulala built-in response file directives

ใช้ `>>` เพื่อเขียน response โดยไม่ overwrite:

```http
### GetUser
GET {{API_URL}}/users/42 HTTP/1.1

>> ./examples/get-user/success.json
```

ตั้งชื่อ example ผ่าน path:

```text
examples/
└── get-user/
    ├── success.json
    ├── not-found.json
    └── unauthorized.json
```

ใช้ `>>!` เฉพาะเมื่อตั้งใจ overwrite:

```http
>>! ./examples/get-user/success.json
```

อย่า auto-save ทุก response และตรวจ token, cookie, email, PII หรือข้อมูลจริง
ก่อน commit example

## Assertions และ report

เพิ่ม post-request script:

```http
### Health
GET {{API_URL}}/health HTTP/1.1

> {%
  client.test("health endpoint", function() {
    assert.responseHas("status", 200, "health should return 200");
    assert.bodyHas("ok", "health response should contain ok");
  });
%}
```

หลังรัน request เปิด response UI แล้วกด `R` เพื่อดู report การใช้ JavaScript
หรือ TypeScript scripts อาจต้องมี runtime/tooling เพิ่มตาม revision ของ
`kulala-core`; inline Lua เป็นทางเลือกเมื่อ project ไม่ต้องการ JS tooling

## Safety

- `local` เป็น default environment ของ config นี้
- ตรวจ environment ด้วย `<leader>ke` ก่อน mutation
- ใช้ `<leader>ki` ตรวจ URL, headers และ substituted variables ก่อนยิง
  production
- อย่า commit `http-client.private.env.json`
- อย่าใส่ secret ลง public env, `.http`, response examples หรือ assertions
- named examples ไม่เก็บ headers แต่ response body ยังอาจมี secret/PII และถูก
  เก็บเป็น plaintext ใน `.kulala/examples/`; เพิ่ม directory นี้ใน
  `.gitignore` หาก project นี้ต้องการเก็บ examples เป็น private
- ระวัง `client.global` เพราะ persist และมี scope กว้างกว่า buffer
- ตั้งชื่อ request ให้ชัด เช่น `CreateUser` หรือ `DeleteInvoice`
- อย่าใช้ `<leader>ka` กับ collection ที่มี mutation โดยไม่ได้อ่านทุก block

## Troubleshooting

### ไม่มี syntax highlighting หรือ Kulala ไม่โหลด

ตรวจ:

```vim
:set filetype?
:checkhealth vim.pack
:lua require("kulala").version()
```

filetype ต้องเป็น `http` หรือ `rest` และ `tree-sitter` ต้องอยู่ใน `PATH`

### ไม่มี completion ใน `.http`

ตรวจ:

```vim
:LspInfo
```

ควรเห็น client ชื่อ `kulala-core-lsp` หลัง backend/parser พร้อมแล้ว ถ้าเป็น
GraphQL ให้ตรวจว่าใช้ method `GRAPHQL` และดาวน์โหลด schema ด้วย
`<leader>kg`

### Environment ไม่ตรง

1. กด `<leader>ke` แล้วตรวจ environment ที่เลือก
2. ใช้ `<leader>ki` ดู resolved request
3. ค้นหา public/private env ทุกระดับจาก directory ของ `.http` ย้อนถึง
   repository root
4. ตรวจว่า subdirectory file override key เดียวกับ root หรือไม่

### แก้ env file แล้ว picker ยังเห็นค่าเก่า

การ save `http-client.env.json`, `http-client.private.env.json` หรือ
`kuba.yaml` จะ invalidate catalog และ reload HTTP buffers ที่เปิดอยู่ให้อัตโนมัติ
หากยังไม่เปลี่ยนให้ reopen buffer หรือ restart Neovim และตรวจว่าแก้ไฟล์ใน
hierarchy ของ request ปัจจุบันจริง

### Result buffers ไม่ควรอยู่ใน session

workspace session เก็บเฉพาะ regular files จึง omit
`kulala_ui`/`kulala_result`/`kulala_example`/`kulala_ws_input` โดยไม่ต้องปิด
buffer เหล่านี้ก่อน save ส่วน runtime globals ของ `kulala-core` persist แยกจาก editor session

### `<leader>kv` ไม่พบ example

- example จะแยกตาม nearest project/environment root เดียวกับ environment
  workflow; ตรวจว่าเปิด request ใต้ root เดิม
- block ต้องมีชื่อ `### Name` และต้องได้รับ HTTP response จริง
- storage อยู่ใต้ `<project-root>/.kulala/examples/`
- example history อยู่บน disk แต่ response history ปกติอยู่เฉพาะ process

## Compatibility boundary

workflow นี้ใช้ public `kulala.api.on("after_request", ...)` เป็นหลัก แต่ยังต้อง
เรียก internal environment catalog, Markdown formatter และ transient response
UI บางส่วน การเรียกเหล่านี้รวมไว้ที่ `plugins.kulala.upstream` เพียงจุดเดียว
เมื่ออัปเดต Kulala ให้รัน test suite และอ่าน `:help kulala.NEWS`; หาก upstream
เปลี่ยน internal module ให้แก้ adapter นี้แทนการไล่แก้ result/environment modules

## Upstream help

หลัง Kulala โหลดแล้ว ใช้:

```vim
:help kulala
:help kulala.graphql
:help kulala.dotenv-and-http-client.env.json-support
:help kulala.request-variables
:help kulala.import-and-run-http
:help kulala.testing-and-reporting
```

revision ที่ใช้งานจริงดูจาก `nvim-pack-lock.json`; อัปเดต plugin ด้วย
`:PackUpdate` แล้วอ่าน `:help kulala.NEWS` ก่อนปรับ workflow
