# Leafline Lab

**Does writing your own libraries make an ebook reader faster?**

**Assembly with ASuite was fastest.** Compared with the general build in each language, ASuite cut the wait by 55%, BSuite by 12% and RSuite by 6%. Rattle was effectively tied. [Paired results](results/measurements.md#how-often-did-the-second-build-win)

[Download for Linux x86-64](https://github.com/odcpw/leafline-lab/releases/download/lab-2/leafline-lab-linux-x86_64.tar.gz) · [Shareable chart](assets/reading-times.png) · [Compile times and memory](results/) · [Libraries](LIBRARIES.md)

## Reading speed

Median wait in milliseconds over 18 rounds on one laptop. Lower is faster.

| # | Reader | Open | Find | Text | Rabbit | Jungle | Total |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | Assembly · ASuite | 33.9 | 6.9 | 18.2 | 20.7 | 57.9 | **137.4** |
| 2 | Rust · RSuite | 60.7 | 12.9 | 17.3 | 20.0 | 47.0 | **156.9** |
| 3 | Rust · general | 66.6 | 14.6 | 18.7 | 20.9 | 46.7 | **166.5** |
| 4 | Blood · BSuite | 34.8 | 34.9 | 22.9 | 31.9 | 76.4 | **199.9** |
| 5 | Blood · general | 55.3 | 37.3 | 27.8 | 31.5 | 76.1 | **227.3** |
| 6 | Rattle · RattleSuite | 89.6 | 11.7 | 27.6 | 28.5 | 78.4 | **235.4** |
| 7 | Rattle · general | 90.0 | 11.4 | 27.1 | 28.8 | 80.4 | **237.5** |
| 8 | Assembly · general | 95.5 | 20.4 | 26.4 | 40.4 | 121.2 | **302.8** |
| 9 | Rust · FrankenSuite | 97.5 | 26.9 | 37.7 | 170.3 | 401.3 | **732.9** |

- **Open** starts *The Wind in the Willows* and saves the cover. **Find** reopens it, turns a page and searches.
- **Text** opens *Moby-Dick* and jumps to two search results.
- **Rabbit** and **Jungle** each open an illustrated book, turn two pages and enlarge a picture.

**Total** adds the five waits in each round before taking the median. Pictures count heavily. [How we measured](bench/) · [100-book search](results/#searching-100-books)

## Try it

Unpack the download and enter `leafline-lab`. It includes the source for all nine builds, [100 public-domain books](assets/BOOK-LICENSE.md) and three ready-to-run readers for x86-64-v3 Linux. Use Python 3.11+ and a Kitty-compatible terminal for pictures.

```sh
./leafline try asuite jungle
./leafline try rattle rabbit
./leafline try rattlesuite moby
```

**Space** turns a page, **i** enlarges an illustration, **/** searches and **q** quits. Each demo uses a temporary profile.

Build from source · [Rust](rust/) · [Blood](blood/) · [Rattle](rattle/) · [Assembly](assembly/)

All nine passed the same reading checks. The [feature limits](results/#what-matched) include Rattle’s keyboard-only interface. [Source notices](NOTICE.md)
