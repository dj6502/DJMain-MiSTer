# DJMain for MiSTer

[English](README.md) / 日本語

版ごとの変更点: [RELEASE.ja.md](RELEASE.ja.md)

Happy 28th "20, November"! 11 月 20 日に、このコアを公開できたことをとても嬉しく思います。

このリポジトリは、Konami の DJMain 基板を MiSTer FPGA（DE10-Nano）で動かすコアです。

**ROM とディスクイメージは含みません。** 各自で用意してください。

また、4th MIX ~ THE FINAL までのタイトルはATAのパスワードが必要です。

**ROMやディスクイメージ、ATAのパスワードについては一切質問しないでください**

## なぜ作ったか

beatmania が生まれて 28 年が経ちました。ゲームセンターで見かけることは、もうほとんどありません。

DJMain 基板は HDD を積んでいます。HDD は年月とともに劣化するので、残っている基板の多くはいずれ動かなくなります。

このプロジェクトは音楽ゲームの文化の始祖である beatmaniaの動作環境を保存するために始めました。

### AI を使った開発について

AI にソースを書かせることを好まない人がいることは承知しています。それでも、基板が残っているうちに動作を残すことを優先しました。文化を保存するための取り組みとして受け止めてもらえれば幸いです。

## 対応タイトル

DJMain 基板は 初代beatmania から THE FINAL、Pop'n Music 1 から 3 までに対応しているはずです(すべてのタイトルで未確認)。

他にもDJMain 基板で動くものであれば、mraファイルを作成することで対応が可能です。

<table>
  <tr>
    <td align="center"><img src="docs/titles/bm1stmix.png" width="160" alt="beatmania"><br>beatmania</td>
    <td align="center"><img src="docs/titles/bm2ndmix.png" width="160" alt="beatmania 2nd MIX"><br>2nd MIX</td>
    <td align="center"><img src="docs/titles/bm3rdmix.png" width="160" alt="beatmania 3rd MIX"><br>3rd MIX</td>
    <td align="center"><img src="docs/titles/bmcompmx.png" width="160" alt="beatmania Complete MIX"><br>Complete MIX</td>
    <td align="center"><img src="docs/titles/bm4thmix.png" width="160" alt="beatmania 4th MIX"><br>4th MIX</td>
  </tr>
  <tr>
    <td align="center"><img src="docs/titles/bm5thmix.png" width="160" alt="beatmania 5th MIX"><br>5th MIX</td>
    <td align="center"><img src="docs/titles/bmcompm2.png" width="160" alt="beatmania Complete MIX 2"><br>Complete MIX 2</td>
    <td align="center"><img src="docs/titles/bmclubmx.png" width="160" alt="beatmania Club MIX"><br>Club MIX</td>
    <td align="center"><img src="docs/titles/bmcorerm.png" width="160" alt="beatmania CORE REMIX"><br>CORE REMIX</td>
    <td align="center"><img src="docs/titles/bm6thmix.png" width="160" alt="beatmania 6th MIX"><br>6th MIX</td>
  </tr>
  <tr>
    <td align="center"><img src="docs/titles/bm7thmix.png" width="160" alt="beatmania 7th MIX"><br>7th MIX</td>
    <td align="center"><img src="docs/titles/bmfinal.png" width="160" alt="beatmania THE FINAL"><br>THE FINAL</td>
    <td align="center"><img src="docs/titles/popn1a.png" width="160" alt="Pop'n Music"><br>Pop'n Music</td>
    <td align="center"><img src="docs/titles/popn2.png" width="160" alt="Pop'n Music 2"><br>Pop'n Music 2</td>
    <td align="center"><img src="docs/titles/popn3.png" width="160" alt="Pop'n Music 3"><br>Pop'n Music 3</td>
  </tr>
</table>

| タイトル | ディスクのパスワードが掛かっているか？ |
|---|---|
| beatmania（1st MIX） | - |
| beatmania 2nd MIX | - |
| beatmania 3rd MIX | - |
| beatmania Complete MIX | - |
| beatmania 4th MIX | あり |
| beatmania 5th MIX | あり |
| beatmania Complete MIX 2 | あり |
| beatmania Club MIX | あり |
| beatmania CORE REMIX | あり |
| beatmania 6th MIX | あり |
| beatmania 7th MIX | あり |
| beatmania THE FINAL | あり |
| Pop'n Music | - |
| Pop'n Music 2 | - |
| Pop'n Music 3 | - |

Featuring DREAMS COME TRUE? なんですかそれは？ 🤔

## 使い方

### 用意するもの

- MiSTer（DE10-Nano、32MB の SDRAM 基板、I/O ボード）
- ROM（MAME 形式の zip。例 `bm1stmix.zip`）
- HDD イメージ。MAME の CHD か、それを変換した生のイメージ（下の「HDD イメージを用意する」を参照）
- beatmania 4th MIX 以降は、ディスクのパスワード（下の「ディスクに鍵のかかったタイトル」を参照）

### SD カード上の置き場所

このリポジトリの `releases/` にあるファイルを、下の並びで SD カード（`/media/fat/`）に置いてください。MRA は `_Arcade/_DJMain/` に、rbf は `_Arcade/cores/` に、`MiSTer_chd` は SD カードの一番上に置きます。そのうえで、ROM の zip と HDD イメージを `games/djmain/` に置いてください。

```text
/media/fat/
├── MiSTer_chd                             ← releases/ から。方法 A（CHD）のときだけ必要
├── _Arcade/
│   ├── _DJMain/
│   │   ├── beatmania.mra                  ← releases/ の MRA
│   │   ├── beatmania 2nd MIX.mra
│   │   ├── beatmania 3rd MIX.mra
│   │   ├── beatmania Complete MIX.mra
│   │   ├── beatmania 4th MIX.mra
│   │   ├── beatmania 5th MIX.mra
│   │   ├── beatmania Complete MIX 2.mra
│   │   ├── beatmania Club MIX.mra
│   │   ├── beatmania CORE REMIX.mra
│   │   ├── beatmania 6th MIX.mra
│   │   ├── beatmania 7th MIX.mra
│   │   ├── beatmania THE FINAL.mra
│   │   ├── Pop'n Music.mra
│   │   ├── Pop'n Music 2.mra
│   │   └── Pop'n Music 3.mra
│   └── cores/
│       └── DJMain_YYYYMMDD.rbf            ← releases/ の rbf をそのまま
└── games/
    └── djmain/
        ├── bm1stmix.zip                   ← ROM の zip
        ├── bm2ndmix.zip
        ├── bm3rdmixa.zip
        ├── bmcompmx.zip
        ├── bm4thmix.zip
        ├── bm5thmix.zip
        ├── bmcompm2.zip
        ├── bmclubmx.zip
        ├── bmcorerm.zip
        ├── bm6thmix.zip
        ├── bm7thmix.zip
        ├── bmfinal.zip
        ├── popn1a.zip
        ├── popn2.zip
        ├── popn3.zip
        ├── bm1stmix/
        │   └── bm1stmix.chd               ← HDD イメージ（.chd か .img）
        ├── bm2ndmix/
        │   └── bm2ndmix.img
        ├── bm3rdmixa/
        │   └── bm3rdmixa.img
        ├── bmcompmx/
        │   └── bmcompmx.img
        ├── bm4thmix/
        │   └── bm4thmix.img
        ├── bm5thmix/
        │   └── bm5thmix.img
        ├── bmcompm2/
        │   └── bmcompm2.img
        ├── bmclubmx/
        │   └── bmclubmx.img
        ├── bmcorerm/
        │   └── bmcorerm.img
        ├── bm6thmix/
        │   └── bm6thmix.img
        ├── bm7thmix/
        │   └── bm7thmix.img
        ├── bmfinal/
        │   └── bmfinal.img
        ├── popn1a/
        │   └── popn1a.img
        ├── popn2/
        │   └── popn2.img
        └── popn3/
            └── popn3.img
```

- MRA は専用のフォルダ `_Arcade/_DJMain/` にまとめて置きます。メニューでは Arcade の下の DJMain に並びます。フォルダ名は `_` で始めてください。そうでないと MiSTer のメニューに出ません。コアは `_Arcade/cores/` に置いてください。MiSTer はコアをそこからしか探しません
- MRA の `<rbf>` は `DJMain` を指しています。ファイル名の日付は付けたままで構いません。`_Arcade/cores/` に `DJMain*.rbf` が複数あると、MiSTer は名前の並びで最後のもの（日付が一番新しいもの）を使うので、古いものは消してください
- ROM の zip は、どのタイトルのものも `games/djmain/` に置いてください。HDD イメージは、その下にタイトルごとのフォルダを作って入れると整理できます（`games/djmain/` に直接置いても構いません）。ROM は `games/mame/` には置きません
- HDD イメージは、起動後に OSD の `Mount Disk` で選びます

### HDD イメージを用意する

MAME の HDD は `.chd` というファイルです。使い方は 2 通りあります。どちらでもゲームの動きは同じなので、片方を選んでください。

| | A. CHD をそのまま使う | B. 生のイメージに変換して使う |
| --- | --- | --- |
| 選ぶファイル | `.chd` | `.img` |
| PC での変換 | 不要 | 必要（`chdman`） |
| MiSTer 側の準備 | `MiSTer_chd` を置き、`MiSTer.ini` に 2 行足す | 不要 |
| SD カードの使用量 | 少ない（初代 0.13GB、THE FINAL 2.4GB） | 多い（初代 1.4GB、THE FINAL 10GB） |

#### A. CHD をそのまま使う

標準の MiSTer Main（MiSTer のメニューを動かし、ディスクを読むプログラム）は、このコアの CHD を読めません。そこで、読めるようにした `MiSTer_chd` を `releases/` に入れてあります。使われるのは DJMain のときだけで、標準の Main はそのまま残ります。

1. `releases/MiSTer_chd` を SD カードの一番上に置く（`/media/fat/MiSTer_chd`）
2. `/media/fat/MiSTer.ini` の最後に、次の 2 行を足す（ファイルが無ければ、先に `MiSTer_example.ini` を `MiSTer.ini` という名前で写す）

   ```ini
   [DJMain]
   main=MiSTer_chd
   ```

3. `.chd` をタイトルのフォルダに置く（例 `games/djmain/bm1stmix/bm1stmix.chd`）。ファイル名は何でも構いません
4. タイトルを起動し、OSD の `Mount Disk` で `.chd` を選ぶ

ゲームが起動しないときは、1 と 2 を確かめてください。標準の Main でも `Mount Disk` に `.chd` は出ますが、ゲームからは読めません。`E740` で止まるときは、下の「ディスクに鍵のかかったタイトル」を参照してください。標準の Main に戻すときは、足した 2 行を消してください。

#### B. 生のイメージに変換して使う

標準の Main のままで使えます。`MiSTer_chd` も `MiSTer.ini` の変更も要りません。

1. PC で、`chdman` を使って CHD を展開する。`chdman` は MAME に付属しています（Homebrew なら `brew install rom-tools`）

   ```sh
   chdman extractraw -i 753jaa11.chd -o bm1stmix.img
   ```

   同じことをする `tools/chd2img.sh` も入っています。

   ```sh
   ./tools/chd2img.sh 753jaa11.chd bm1stmix.img
   ```

2. `.img` をタイトルのフォルダに置く（例 `games/djmain/bm1stmix/bm1stmix.img`）
3. タイトルを起動し、OSD の `Mount Disk` で `.img` を選ぶ

### ディスクに鍵のかかったタイトル（4th MIX ~ THE FINAL）

4th MIX 以降のタイトルは、HDD に ATA の利用者パスワードがかかっています。ゲームは起動時に SECURITY UNLOCK（0xF2）でパスワードを HDD へ送り、合ったときだけ HDD が読めるようになります。コアは本物のドライブと同じく、この 2 つを照合します。

**コアにもこのリポジトリにも、パスワードは一切含まれていません。** CHD でも生のイメージでも、コアはパスワードを MRA からしか読みません。そのため、手元のディスクのパスワードを、そのタイトルの MRA に自分で書き足してください。

```xml
    <rom index="2">
        <part>04</part>
    </rom>
    <rom index="3">
        <part>XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX</part>
    </rom>
```

- `<rom index="3">` は、MRA にすでにある `<rom index="2">` の直後に置きます
- `XX` はパスワードの 32 バイトを 16 進数で書いたものです。SECURITY UNLOCK のブロックの語 1〜16 を、ゲームが送る順に、語ごとに上位バイトを先にして並べます
- 無い、または合わないときは、ディスクは開かず、ゲームは E740 で止まります

#### 書き方の例

`Happy 28th birthday, beatmania!!` という 32 文字の文字列がパスワードだったとして考えます（架空の例です。この値で開くディスクはありません）。

1. **文字を 16 進数にする。** 1 文字が 1 バイトです（ASCII）。`␣` は空白です。

   | 文字 | H | a | p | p | y | ␣ | 2 | 8 | t | h | ␣ | b | i | r | t | h |
   |---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
   | 16 進数 | `48` | `61` | `70` | `70` | `79` | `20` | `32` | `38` | `74` | `68` | `20` | `62` | `69` | `72` | `74` | `68` |

   | 文字 | d | a | y | , | ␣ | b | e | a | t | m | a | n | i | a | ! | ! |
   |---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
   | 16 進数 | `64` | `61` | `79` | `2C` | `20` | `62` | `65` | `61` | `74` | `6D` | `61` | `6E` | `69` | `61` | `21` | `21` |

2. **32 バイトにそろえる。** この例はちょうど 32 バイトなので、そのまま使えます。

3. **2 バイトずつ区切ると、ゲームが送る 16 語になる。** 前のバイトが上位、後ろのバイトが下位です。

   ```text
   語 1  語 2  語 3  語 4  語 5  語 6  語 7  語 8
   4861  7070  7920  3238  7468  2062  6972  7468

   語 9  語 10 語 11 語 12 語 13 語 14 語 15 語 16
   6461  792C  2062  6561  746D  616E  6961  2121
   ```

4. **32 バイトを、この順のまま MRA に書く。**

   ```xml
       <rom index="2">
           <part>04</part>
       </rom>
       <rom index="3">
           <part>48 61 70 70 79 20 32 38 74 68 20 62 69 72 74 68 64 61 79 2C 20 62 65 61 74 6D 61 6E 69 61 21 21</part>
       </rom>
   ```

- ちょうど 32 バイト書きます。多くても少なくても鍵は無効になり、ディスクは開きません
- `<rom index="2">` の `04` は MRA にすでに書いてあります。変えないでください
- 本物のパスワードが文字列だとは限りません。どんな値でも、語 1〜16 を上位バイト先で並べる、という決まりは同じです

#### 手元の値が 34 バイトの配列の形の場合

同じ例が、次のような 34 バイトの配列で書かれていたとします。

```c
{
    0x00, 0x00,
    0x61, 0x48, 0x70, 0x70, 0x20, 0x79, 0x38, 0x32,
    0x68, 0x74, 0x62, 0x20, 0x72, 0x69, 0x68, 0x74,
    0x61, 0x64, 0x2c, 0x79, 0x62, 0x20, 0x61, 0x65,
    0x6d, 0x74, 0x6e, 0x61, 0x61, 0x69, 0x21, 0x21
};
```

この形は MRA とは並びが 2 点違うので、直してから書きます。

1. **先頭の 2 バイト（`0x00, 0x00`）を外す。** これは語 0 で、パスワードではありません
2. **残りの 32 バイトを、2 バイトずつ入れ替える。** この形は各語の下位バイトが先に並んでいます。`0x61, 0x48` → `48 61`、`0x20, 0x79` → `79 20` のように、組ごとに前後を入れ替えます
3. **入れ替えた 32 バイトを、そのまま MRA に書く。** 上の例と同じ `48 61 70 70 79 20 32 38 …` になります

入れ替えずに `61 48 70 70 …` と書くと、鍵は合いません。

パスワードを Issue や Pull Request に貼らないでください。貼られたものは削除します。権利者から求められた場合は、鍵のかかったタイトルへの対応を取り下げます。

### 遊ぶ

1. MiSTer のメニューから `beatmania` の MRA を選ぶ
2. OSD の `Mount Disk` で、HDD イメージを選ぶ
3. 読み込みが終わると、ゲームが起動する

ROM とディスクの組み合わせが違う場合は、コアが起動時に照合して画面に知らせます。

### Judgement window

譜面の一部は、GREAT の幅が 3 フレームしかありません。OSD の `Judgement window` は**既定で Off** です。

| 設定 | 変わること |
| --- | --- |
| `Off` | 何も変えません |
| `Listed` | MRA の `<rom index="5">` に載っている譜面を、下の標準の判定幅にします |
| `Wide All` | 全譜面が対象です。標準より狭い判定幅は標準まで広げ、もともと広いものはそのままにします。`Wide All` のときだけ出る `GREAT extra` で、GREAT をさらに前後 0〜3 フレームずつ広げられます |

標準の判定幅は次のとおりです。数値は、ノーツの位置を 0 としたフレーム数です。

| 判定 | 早い側 | 遅い側 |
| --- | --- | --- |
| GREAT | -2 | +4 |
| GOOD | -10 | +12 |
| BAD | -16 | +18 |

- 切り替えは次の曲から効きます。ゲームが判定幅を読むのは、曲の開始時に 1 回だけです
- 難易度が変わるので、スコアはオリジナルと比べられません
- ゲームの ROM とディスクイメージは書き換えません。コアは、CPU がワーク RAM から読む値だけを差し替えます

#### Listed で変わる曲

beatmania を遊んだことがある人なら、ジャストで押したつもりなのに GOOD や BAD になる譜面に、心当たりがあると思います。

これらの譜面は、ノーツのタイミングがずれているわけではありません。判定の幅がとても狭いのです。GREAT になる幅は 3 フレーム（約 52ms）しかなく、標準の 7 フレーム（約 121ms）の半分以下です。そのため、少し早い・遅いだけで GOOD になり、ずれているように感じます。

`Listed` は、こうした判定の特に厳しい譜面だけを対象に、GREAT・GOOD・BAD の幅を標準の値に置き換えます。

| タイトル | 曲 |
| --- | --- |
| beatmania | 2 gorgeous 4 U, LOVE SO GROOVY, e-motion（曲名は推定） |
| 2nd MIX | 2 gorgeous 4 U, LOVE SO GROOVY, e-motion, LOVE SO GROOVY (Nite's After Luv mix), Deep Clear Eyes, Acid Bomb, Do you love me? |
| 3rd MIX | LOVE SO GROOVY, Deep Clear Eyes, Do you love me?, area code, 20,November、ほかに曲名が分かっていない譜面 6 個 |
| Complete MIX | Acid Bomb, 20,November, 2 gorgeous 4 U, LOVE SO GROOVY, e-motion, LOVE SO GROOVY (Nite's After Luv mix), Deep Clear Eyes, Do you love me?, area code, Luv to me、ほかに曲名が分かっていない譜面 5 個 |
| Complete MIX 2 | Do you love me?, Deep Clear Eyes, LOVE SO GROOVY、ほかに曲名が分かっていない譜面 9 個 |
| CORE REMIX | LOVE SO GROOVY, 2 gorgeous 4U, greed eater、ほかに曲名が分かっていない譜面 10 個 |
| THE FINAL | Do you love me?, LOVE SO GROOVY, Deep Clear Eyes, e-motion, 20,November, Acid Bomb, 2 gorgeous 4U, greed eater, area code、ほかに曲名が分かっていない譜面 2 個 |
| 4th〜7th MIX、Club MIX | なし |

1 曲に複数の譜面が載っていることがあります。`greed eater` は、実際には `2 gorgeous 4U` の別の譜面かもしれません。

#### Wide All

`Wide All` を選ぶと、**すべての曲**の判定幅を広げます。標準より狭い幅は標準まで広げ、もともと広いものはそのままにします。選ぶと `GREAT extra` の項目が現れるので、GREAT をさらに広げるフレーム数を `+0`〜`+3` から選んでください。

**とても危険なオプションです。人を駄目にします。ゲームに甘やかされたい人だけが使ってください。**

### 操作

| 機能 | 既定の割り当て |
| --- | --- |
| 鍵盤 1-5 | ボタン 1-5 |
| ターンテーブル | 左右（アナログ軸があればそれ、無ければ方向キー） |
| Start | Start |
| Select（エフェクト） | Select |
| コイン | Coin |

PlayStation 用の beatmania コントローラを USB 変換器でつなぐ場合の設定は、[docs/mister_input.md](docs/mister_input.md) にあります。

コイン・テストは 1P 側のパッドからだけ入ります。1P・2P にどのパッドを使うかは、OSD の `Pad1`・`Pad2` で選べます。

#### 同じ機種のコントローラを 2 台以上つなぐ場合

MiSTer はボタンの割り当てを、USB の VID:PID（機種ごとの番号）ごとに保存します。同じ VID:PID のコントローラが 2 台あると、1P と 2P で同じ割り当てを使うことになり、片方で割り当て直すと、もう片方も変わります。Arduino などで自作したコントローラは、同じ VID:PID になりがちです。

- 自作のコントローラなら、2 台目以降の VID:PID を変えて書き込むのが確実です。Arduino Leonardo（Pro Micro）なら、Arduino IDE の `boards.txt` にある `leonardo.build.pid` を一時的に別の値にして書き込み、終わったら元に戻します。実在する製品の番号は避けてください
- MiSTer 本体にも、同じ機種を USB ポートごとに区別する設定（`MiSTer.ini` の `controller_unique_mapping`）があります
- VID:PID を変えたコントローラは、MiSTer からは新しい機器に見えます。`Define joystick buttons` から割り当てをやり直してください

OSD のターンテーブルの設定は次のとおりです。

| 項目 | 意味 |
| --- | --- |
| `Turntable speed` | 回し続けたとき、曲リストが 1 秒に何項目進むか。2〜12、既定は 4 |
| `Turntable accel` | 長く回したときに、さらに速くする |
| `Turntable invert` | 回す向きを逆にする |
| `Turntable first step` | 回し始めの 1 発目の大きさ。既定の `8 units` なら、小さく回しても必ず 1 項目進む |

### CPU と起動

| 項目 | 意味 |
| --- | --- |
| `Fast boot` | 電源投入時の自己診断を早く終わらせる。起動時間の大半（4th MIX で約 1 分）を占めるメモリテストがすぐに合格を返し、ゲームが最初にディスクを読むまで CPU を速く動かす。ROM は書き換えないので、ROM のチェックサムも通る。既定は `Off` |
| `CPU speed` | CPU のクロック。既定の `16MHz` は基板の 68EC020 と同じ。`8MHz`・`4MHz` にするとゲームが遅くなる |
| `Bus cycle` | CPU がメモリを 1 回読み書きするのにかけるクロック数。既定の `4clk` が実基板と同じ（68020 のバスサイクル 3 クロックとウェイト 1）。`3clk` だとゲームがわずかに速くなり、2nd MIX ではタイトル曲の最後のボーカルが途中で切れる。`5clk`・`6clk` は遅くなり、`Off` は余分なクロックを一切かけない |

遊ぶときは `CPU speed` と `Bus cycle` を既定のままにしてください。ほかの値ではゲームのタイミングが変わります。

## ビルド方法

Quartus Prime Lite 17.1 が必要です。

```sh
git clone --recurse-submodules https://github.com/dj6502/DJMain-MiSTer.git
cd DJMain-MiSTer
./cpu/apply.sh                 # TG68K.C を取り込み、このコア用の差分を当てる
quartus_sh --flow compile DJMain
```

`./cpu/apply.sh` のあとなら、Quartus の画面から `DJMain.qpf` を開いてコンパイルしても同じです。出来上がりは `output_files/DJMain.rbf` です。

- submodule を取らずに clone した場合は、`git submodule update --init --recursive` を先に実行してください
- CPU コアの TG68K.C は submodule（`third_party/TG68K.C`）です。`cpu/apply.sh` がそこから `cpu/` へ写し、`cpu/djmain.patch` を当てます。実行には `sh` と `patch` が要ります（Windows なら WSL か Git Bash で）
- `core_id.vh` の日付は、OSD の一番下に出ます。自分でビルドしたものと見分けるときに書き換えてください

### MiSTer_chd

`releases/MiSTer_chd` は、[Main_MiSTer](https://github.com/MiSTer-devel/Main_MiSTer) のコミット `089b77faa044919d82669e3d4d84fb5d25480832` に `main/djmain-chd.patch` を当てたものです。ビルドには、Main_MiSTer が指定する ARM 用のツールチェーンを使います。`DJMain-MiSTer` が置いてあるフォルダで実行してください。

```sh
git clone https://github.com/MiSTer-devel/Main_MiSTer.git
cd Main_MiSTer
git checkout 089b77faa044
git apply ../DJMain-MiSTer/main/djmain-chd.patch
make                           # 出来上がりは bin/MiSTer
```

### 大きい ROM

このコアは、基板に載っているものより大きい ROM を使えます。上に挙げたタイトルは使いません。自分で MRA を作るときのためのものです。各 ROM の先頭の位置は変わらないので、これまでの MRA はそのまま動きます。

| ROM | 基板 | 最大 | `index="0"` の中の位置 |
| --- | --- | --- | --- |
| プログラム | 1MB | 4MB | 0x000000。1MB から先は 0x500000（CPU の 0x100000-0x3FFFFF） |
| スプライト | 2MB | 4MB | 0x100000 |
| タイル | 2MB | 8MB | 0x800000（タイルの属性のビット 8-9 が、番号のビット 16-17） |

## 既知の問題

- **曲を選んだ直後に、ごく稀に固まる。** この瞬間はゲームがディスクを読む唯一のタイミングなので、IDE か SDRAM の取り合いを疑っています。再現できていません
- **初代 beatmania が、選曲画面の前に `E730 HDD ERROR` で一度だけ止まった。** その後 11 回起動しても起きず、原因は分かっていません

## ライセンス

Copyright (C) 2026 DJ 6502

GPL-3.0-or-later です。全文は [LICENSE](LICENSE) にあります。

取り込んでいる部品のライセンスは次のとおりです。

| 部品 | 場所 | ライセンス |
| --- | --- | --- |
| TG68K.C（Tobias Gubener） | `third_party/TG68K.C`（git submodule）。このコア用の差分は `cpu/djmain.patch` | LGPL-3.0-or-later |
| SDRAM 制御器（Sorgelig の `sdram.sv` を VHDL に移植） | `rtl/sdram.vhd` | GPL-3.0 |
| MiSTer の Main プログラム（Main_MiSTer） | `releases/MiSTer_chd`。このコア用の差分は `main/djmain-chd.patch` | GPL-3.0 |
| MiSTer の枠組み（Template_MiSTer） | `sys/`（git submodule） | GPL-2.0-or-later |
| 仕様書として読んだ MAME 0.289 のソース（smf、Olivier Galibert、David Haywood） | [LICENSE-MAME](LICENSE-MAME) | BSD-3-Clause |

beatmania、pop'n music は Konami Digital Entertainment の商標です。このプロジェクトは Konami とは関係がありません。

## 謝辞

- **MAME の開発者の方々**。このコアは、MAME 0.289 の `djmain.cpp`、`k054539.cpp`、`k054156_k054157_k056832.cpp`、`k055555.cpp` を仕様書として読み、その振る舞いを計測して作りました。これらのファイルは BSD-3-Clause で、表記は [LICENSE-MAME](LICENSE-MAME) にあります。
- **Tobias Gubener 氏**。MC68EC020 を担う 68000 系 CPU コア TG68K.C を使わせてもらいました
- **Sorgelig 氏と MiSTer-devel の方々**。MiSTer の枠組みと SDRAM 制御器を使わせてもらいました
- **beatmania と、それを生み出した Konami のStaff**。
