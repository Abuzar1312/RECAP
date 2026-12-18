# RECAP - energy community micro-grid model

Scripts that generate a Simulink model of a small energy community from
`models/EC.slx`. The homes come in four types:

| House block | Home type |
|---|---|
| House 1 | grid only |
| House 2 | solar panel + battery |
| House 3 | solar panel, no battery |
| House 4 | battery, no solar panel |

## Requirements

MATLAB R2024b with Simulink, Simscape and Simscape Electrical.

## How to run

Full steps, with every command explained: [HOW_TO_RUN.md](HOW_TO_RUN.md). Short version:

1. Download or clone this repository.
2. Open MATLAB and go to the repository folder:
   ```matlab
   cd path/to/RECAP
   ```
3. Set up the project (first time only):
   ```matlab
   setupProject
   ```
   Next time, just open `RECAP.prj`.
4. Build the model:
   ```matlab
   makeCommunity
   ```
   A window asks how many homes of each type. Enter the numbers, click OK,
   then click **Build now**. The model is saved as `models/normal_model.slx`
   (takes a few minutes).

   To skip the window and use the default community (10, 20, 15, 5 homes):
   ```matlab
   build_normal_model
   ```
5. Open the model:
   ```matlab
   open_system('normal_model')
   ```
   Press Run to simulate 24 hours. Double-click a house block to see its homes.

Optional, to save the 24 h results as CSV files in `data/normal/`:
```matlab
exportNormalData
checkNormalData
```

## Files

```
HOW_TO_RUN.md                step-by-step instructions
setupProject.m               creates the MATLAB project
models/EC.slx                original model from the RECAP paper (do not edit)
data/raw/                    24 h solar and load profiles
scripts/makeCommunity.m      pop-up for the number of homes, then builds
scripts/build_normal_model.m builds normal_model.slx
scripts/microgrid_params.m   all model parameters
scripts/startupProject.m     runs by itself when the project opens
scripts/shutdownProject.m    runs by itself when the project closes
docs/dfd/                    data flow diagrams
```
