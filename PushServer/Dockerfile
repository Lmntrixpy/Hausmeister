FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY hausmeister_push ./hausmeister_push
RUN useradd --system --uid 1000 hausmeister && mkdir /data && chown hausmeister /data
USER hausmeister
ENV DATA_PATH=/data/registrations.json PORT=8787
EXPOSE 8787
CMD ["python", "-m", "hausmeister_push"]
