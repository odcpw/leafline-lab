# Leafline results

36 measured rounds per build. Times are medians in milliseconds. Lower is faster.

## The Wind in the Willows

| Build | First text | Text + PNG | Cached text | Page | Find | Inspect |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: |
| rust | 13.860 | 66.109 | 12.058 | 0.720 | 1.494 | 62.055 |
| blood | 54.170 | 54.262 | 34.437 | 0.444 | 2.132 | 53.864 |
| rattle | 89.491 | 89.640 | 9.919 | 0.802 | 1.175 | 88.158 |
| assembly | 19.411 | 94.069 | 19.605 | 0.123 | 0.136 | 90.196 |
| frankensuite | 22.072 | 93.092 | 19.200 | 1.551 | 3.583 | 84.940 |
| rsuite | 13.135 | 60.415 | 11.269 | 0.477 | 0.635 | 57.119 |
| bsuite | 33.963 | 34.050 | 33.327 | 0.477 | 0.492 | 33.526 |
| rattlesuite | 89.151 | 89.300 | 9.949 | 0.816 | 1.728 | 88.547 |
| asuite | 8.032 | 33.605 | 6.289 | 0.148 | 0.100 | 29.647 |

## Moby-Dick

| Build | Open | Find 1 | Jump 1 | Find 2 | Jump 2 |
| :--- | ---: | ---: | ---: | ---: | ---: |
| rust | 15.086 | 1.114 | 0.733 | 1.225 | 0.671 |
| blood | 20.274 | 3.286 | 0.214 | 4.232 | 0.231 |
| rattle | 12.965 | 2.111 | 5.331 | 2.387 | 5.343 |
| assembly | 17.257 | 0.094 | 2.807 | 0.100 | 4.059 |
| frankensuite | 22.192 | 3.999 | 1.886 | 1.120 | 2.160 |
| rsuite | 14.089 | 0.879 | 0.458 | 1.155 | 0.473 |
| bsuite | 19.727 | 1.060 | 0.256 | 2.673 | 0.233 |
| rattlesuite | 13.113 | 2.466 | 5.120 | 3.249 | 5.111 |
| asuite | 11.429 | 0.074 | 2.080 | 0.092 | 2.221 |

## The Tale of Peter Rabbit

| Build | Cover | First picture | Second picture | Enlarge | CPU |
| :--- | ---: | ---: | ---: | ---: | ---: |
| rust | 15.485 | 3.817 | 1.193 | 0.753 | 18.209 |
| blood | 22.476 | 7.180 | 1.486 | 1.007 | 29.977 |
| rattle | 17.515 | 9.072 | 1.727 | 0.278 | 23.029 |
| assembly | 26.936 | 11.312 | 1.251 | 0.452 | 38.111 |
| frankensuite | 35.722 | 20.321 | 2.760 | 1.474 | 58.364 |
| rsuite | 14.698 | 3.739 | 1.130 | 0.731 | 17.391 |
| bsuite | 22.295 | 7.146 | 1.454 | 1.207 | 29.919 |
| rattlesuite | 17.605 | 8.628 | 1.720 | 0.278 | 22.622 |
| asuite | 14.436 | 5.108 | 0.858 | 0.552 | 17.188 |

## The Jungle Book

| Build | Cover | First picture | Second picture | Enlarge | CPU |
| :--- | ---: | ---: | ---: | ---: | ---: |
| rust | 19.278 | 16.287 | 10.587 | 0.356 | 37.200 |
| blood | 37.383 | 19.981 | 17.731 | 0.926 | 69.787 |
| rattle | 26.144 | 28.885 | 24.241 | 0.146 | 63.349 |
| assembly | 31.456 | 46.645 | 35.928 | 4.856 | 107.318 |
| frankensuite | 41.558 | 70.368 | 55.748 | 0.738 | 162.141 |
| rsuite | 18.536 | 16.841 | 10.790 | 0.369 | 36.931 |
| bsuite | 37.138 | 19.992 | 17.890 | 0.978 | 69.624 |
| rattlesuite | 24.844 | 27.784 | 24.222 | 0.148 | 61.127 |
| asuite | 15.448 | 20.002 | 16.281 | 5.418 | 42.938 |

## Returning to a book

| Build | Bookmark | Save note | Reopen | Read notes |
| :--- | ---: | ---: | ---: | ---: |
| rust | 0.380 | 1.017 | 12.565 | 0.234 |
| blood | 0.354 | 0.469 | 34.757 | 0.169 |
| rattle | 0.441 | 0.465 | 9.407 | 0.120 |
| assembly | 0.089 | 0.113 | 19.774 | 0.330 |
| frankensuite | 1.342 | 2.007 | 18.604 | 0.440 |
| rsuite | 0.253 | 0.751 | 11.957 | 0.220 |
| bsuite | 0.329 | 0.530 | 33.552 | 0.196 |
| rattlesuite | 0.512 | 0.462 | 9.472 | 0.124 |
| asuite | 0.134 | 0.137 | 7.474 | 0.301 |

## Reading times by block

Each column shows the median total wait over one block. Every reader appears in every position once per block.

| Build | Forward | Reverse | Forward 2 | Reverse 2 |
| :--- | ---: | ---: | ---: | ---: |
| rust | 165.8 | 167.5 | 168.0 | 165.8 |
| blood | 228.4 | 228.1 | 228.9 | 227.2 |
| rattle | 237.9 | 240.4 | 236.6 | 237.1 |
| assembly | 299.3 | 300.9 | 299.7 | 300.8 |
| frankensuite | 377.0 | 378.0 | 377.6 | 377.5 |
| rsuite | 157.3 | 156.6 | 157.2 | 157.6 |
| bsuite | 201.1 | 200.5 | 200.7 | 199.3 |
| rattlesuite | 236.7 | 237.4 | 236.2 | 234.3 |
| asuite | 137.9 | 138.9 | 138.8 | 138.0 |

## Memory, file sizes and processor time

Memory values are in MiB. The shared files column counts whole mapped library files once per process. The CPU columns cover the whole interactive run, including saving state and exiting.

| Build | Executable | Shared files | Idle RSS | Idle PSS | Find RSS | Fresh CPU ms | Cached CPU ms |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| rust | 10.372 | 5.394 | 12.71 | 9.01 | 13.16 | 64.35 | 14.28 |
| blood | 3.534 | 18.411 | 31.22 | 27.06 | 31.22 | 54.99 | 37.32 |
| rattle | 1.043 | 0.000 | 5.75 | 5.75 | 5.75 | 89.55 | 10.60 |
| assembly | 0.147 | 78.338 | 21.00 | 11.58 | 21.00 | 93.20 | 22.32 |
| frankensuite | 56.906 | 3.747 | 43.55 | 40.94 | 45.07 | 92.18 | 23.99 |
| rsuite | 8.767 | 3.747 | 9.65 | 7.33 | 9.65 | 58.75 | 12.41 |
| bsuite | 3.534 | 18.411 | 31.26 | 27.08 | 31.26 | 34.88 | 34.87 |
| rattlesuite | 1.043 | 0.000 | 5.75 | 5.75 | 5.75 | 89.37 | 11.12 |
| asuite | 0.512 | 0.000 | 2.97 | 2.97 | 2.98 | 31.29 | 7.79 |

## Memory while viewing the enlarged image (MiB)

| Build | Rabbit RSS | Rabbit PSS | Jungle RSS | Jungle PSS |
| :--- | ---: | ---: | ---: | ---: |
| rust | 12.58 | 8.89 | 18.03 | 14.33 |
| blood | 16.11 | 11.88 | 33.34 | 29.07 |
| rattle | 12.62 | 12.62 | 34.20 | 34.20 |
| assembly | 21.60 | 11.94 | 28.16 | 18.57 |
| frankensuite | 47.74 | 45.11 | 61.35 | 58.71 |
| rsuite | 9.35 | 7.06 | 14.90 | 12.58 |
| bsuite | 16.12 | 11.87 | 33.31 | 29.08 |
| rattlesuite | 12.62 | 12.62 | 34.20 | 34.20 |
| asuite | 2.41 | 2.41 | 6.48 | 6.48 |

## How often did the second build win?

For each pair, compare the five-task totals within the same round. Negative percentages mean the second build finished faster. The range covers the middle half of the paired changes. The main chart compares the two median totals, so its percentages can differ from the median of these per-round changes.

| Pair | Median change | Middle half | Wins |
| :--- | ---: | ---: | ---: |
| rust → frankensuite | +126.6% | +125.1% to +127.5% | 0/36 |
| rust → rsuite | -5.9% | -6.7% to -4.5% | 35/36 |
| blood → bsuite | -12.0% | -12.6% to -11.4% | 36/36 |
| assembly → asuite | -53.8% | -54.3% to -53.5% | 36/36 |
| rattle → rattlesuite | -1.0% | -1.5% to +0.1% | 25/36 |
| frankensuite → rsuite | -58.3% | -58.7% to -57.9% | 36/36 |
