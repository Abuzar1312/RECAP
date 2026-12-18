# How to run RECAP on your computer

## 1. What you need

- MATLAB R2024b (or newer) with Simulink, Simscape and Simscape Electrical.
- This repository, downloaded or cloned:
  ```
  git clone https://github.com/aliTanveer458/RECAP.git
  ```
  Or use Code -> Download ZIP on GitHub and unzip it.

## 2. The commands

Open MATLAB, go to the repository folder (`cd path/to/RECAP`) and type
these in order. Wait for each one to finish before typing the next.

| # | Command | What it does | Needed? |
|---|---|---|---|
| 1 | `setupProject` | Creates the MATLAB project `RECAP.prj` and adds the folders to the path. | Yes, first time only |
| 2 | `makeCommunity` | Asks how many homes of each type, then builds `models/normal_model.slx` (click **Build now**). | Yes |
| 3 | `open_system('normal_model')` and press **Run** | Opens the model and simulates 24 hours. | Optional, to look at the scopes |
| 4 | `exportNormalData` | Runs 24 hours and saves six CSV files in `data/normal/`. | Optional, for the data |
| 5 | `checkNormalData` | Checks the CSV files. Every row should say `pass`. | Optional, after step 4 |
| 6 | `projectStatus` | Lists which files exist and which are still missing. | Optional |

`build_normal_model` can be used instead of step 2. It builds the model
with the default community (10, 20, 15 and 5 homes) without the window.

## 3. Next time

Double-click `RECAP.prj` (or run `openProject('path/to/RECAP')`) and go
straight to step 2, 3 or 4.

## 4. Files you do not run

`startupProject`, `shutdownProject`, `microgrid_params` and
`microgrid_signals` are called by the other scripts and by the project
itself. You never type them.

## 5. Not in the repository

`models/normal_model.slx` and the CSV files are made on your own computer by
the commands above, so they are not uploaded.
