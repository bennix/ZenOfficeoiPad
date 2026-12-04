#ifndef ZENOFFICE_WORKBOOK_ENGINE_H
#define ZENOFFICE_WORKBOOK_ENGINE_H
#ifdef __cplusplus
extern "C" {
#endif
char *ios_xlsx_request(const char *input);
void ios_xlsx_free(char *value);
#ifdef __cplusplus
}
#endif
#endif
