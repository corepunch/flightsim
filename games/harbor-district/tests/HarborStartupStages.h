#pragma once
#if HARBOR_STARTUP_STAGES
void HarborStartupStage(const char *label);
#else
static inline void HarborStartupStage(const char *label) { (void)label; }
#endif
